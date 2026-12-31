// What the pull request list knows about pull requests and worktrees, without
// anything from herdr, so it can be tested outside the app.

const PASSED = ["SUCCESS", "SKIPPED", "NEUTRAL"];
const RUNNING = ["PENDING", "EXPECTED"];

// A run that was replaced keeps its failed checks on the commit, and GitHub's
// own state counts them.
function newestChecks(checks) {
  const newest = {};
  for (const { checkSuite } of checks) {
    const run = checkSuite?.workflowRun;
    if (run) newest[run.workflow.name] = Math.max(newest[run.workflow.name] ?? 0, run.runNumber);
  }
  return checks.filter(({ checkSuite }) => {
    const run = checkSuite?.workflowRun;
    return !run || run.runNumber === newest[run.workflow.name];
  });
}

// A workflow's check has a status and a conclusion, any other one a state.
function resultOf(check) {
  if (check.state) {
    return check.state;
  } else if (check.status === "COMPLETED") {
    return check.conclusion;
  } else {
    return "PENDING";
  }
}

function ciState(pr) {
  const rollup = pr.commits.nodes[0]?.commit.statusCheckRollup;
  if (!rollup) return null;

  const results = rollup.contexts.pageInfo.hasNextPage
    ? [rollup.state]
    : newestChecks(rollup.contexts.nodes).map(resultOf);
  if (results.every((result) => PASSED.includes(result))) {
    return "passed";
  } else if (results.every((result) => PASSED.includes(result) || RUNNING.includes(result))) {
    return "running";
  } else {
    return "failed";
  }
}

// Once a code owner approves, GitHub removes the request.
function needsApproval(pr) {
  const askedOwner = pr.reviewRequests.nodes.some(({ asCodeOwner }) => asCodeOwner);
  return !pr.isDraft && (askedOwner || pr.reviewDecision === "REVIEW_REQUIRED");
}

export function status(pr) {
  const ci = ciState(pr);
  const blockers = [];
  if (ci === "failed" && !pr.isDraft) blockers.push("CI failed");
  if (pr.mergeable === "CONFLICTING") blockers.push("Merge conflict");
  if (pr.reviewDecision === "CHANGES_REQUESTED") blockers.push("Changes requested");

  if (blockers.length > 0) {
    return { level: "blocked", reason: blockers.join(", ") };
  } else if (ci === "running") {
    return { level: "waiting", reason: "CI is running" };
  } else if (needsApproval(pr)) {
    return { level: "review", reason: "Waiting for approval" };
  } else if (ci === "passed") {
    return { level: "ready", reason: "CI passed" };
  } else if (ci === "failed") {
    return { level: "unknown", reason: "CI failed" };
  } else {
    return { level: "unknown", reason: "No CI" };
  }
}

// Whether its status can change soon, without anyone doing something.
export function isBusy(pr) {
  return Boolean(pr.autoMergeRequest) || status(pr).level === "waiting";
}

function stackedOn(pr, base) {
  if (base) {
    return `#${base.number}`;
  } else if (pr.baseRefName !== pr.baseRepository.defaultBranchRef.name) {
    return pr.baseRefName;
  } else {
    return null;
  }
}

// GitHub's search for the list, from the props of the mod.
export function searchFor({ repository, search }) {
  const scope = repository ? `repo:${repository}` : search;
  return ["is:pr is:open involves:@me sort:created-desc", scope].filter(Boolean).join(" ");
}

function isBasedOn(pr, other) {
  return other !== pr
    && !other.isCrossRepository
    && other.baseRepository.nameWithOwner === pr.baseRepository.nameWithOwner
    && other.headRefName === pr.baseRefName;
}

// The rows of the list, with each stacked pull request under its base.
export function stackRows(pullRequests) {
  const baseOf = (pr) => pullRequests.find((other) => isBasedOn(pr, other));
  const rows = [];
  const add = (pr, depth) => {
    if (rows.some((row) => row.pr === pr)) return;
    rows.push({ pr, depth, stackedOn: stackedOn(pr, baseOf(pr)) });
    pullRequests.filter((other) => baseOf(other) === pr).forEach((other) => add(other, depth + 1));
  };
  pullRequests.filter((pr) => !baseOf(pr)).forEach((pr) => add(pr, 0));
  // Those based on each other have no first one.
  pullRequests.forEach((pr) => add(pr, 0));
  return rows;
}

// From `git worktree list --porcelain`: { branch: path }.
export function worktreesByBranch(porcelain) {
  const worktrees = {};
  let path;
  for (const line of porcelain.split("\n")) {
    if (line.startsWith("worktree ")) {
      path = line.slice("worktree ".length);
    } else if (line.startsWith("branch refs/heads/")) {
      worktrees[line.slice("branch refs/heads/".length)] = path;
    }
  }
  return worktrees;
}

// Lists the git checkouts directly in a folder, for `sh -c`, in one go as they can
// be on another machine. $1 is the folder, which can start with ~.
export const LIST_CHECKOUTS = `
case "$1" in
  "~"*) folder="$HOME\${1#"~"}" ;;
  *) folder="$1" ;;
esac
cd "$folder" || exit
for checkout in "$PWD"/*/; do
  if [ -d "$checkout/.git" ]; then
    echo "checkout \${checkout%/}"
    echo "origin $(git -C "$checkout" remote get-url origin 2>/dev/null)"
    git -C "$checkout" worktree list --porcelain
  fi
done
`;

export function repositoryKey(nameWithOwner) {
  return nameWithOwner.toLowerCase();
}

// From what LIST_CHECKOUTS prints: { "owner/name": { folder, worktrees } }.
export function checkoutsByRepository(list) {
  const checkouts = {};
  for (const entry of list.split(/^checkout /m).slice(1)) {
    const [folder, origin, ...worktrees] = entry.split("\n");
    const repository = origin.match(/github\.com[:/](.+?)(\.git)?\/?$/)?.[1];
    if (repository) {
      checkouts[repositoryKey(repository)] = { folder, worktrees: worktreesByBranch(worktrees.join("\n")) };
    }
  }
  return checkouts;
}

// bin/worktree names its review branches pr-<number>.
export function worktreeOf(pr, worktrees) {
  const review = worktrees[`pr-${pr.number}`] ?? null;
  if (pr.isCrossRepository) {
    return review;
  } else {
    return worktrees[pr.headRefName] ?? review;
  }
}

// A space is where its first terminal is now, or else where it was made.
export function spaceIn(path, spaces, panes, machine = null) {
  const isInside = (space) => {
    const tabs = space.tabs.map((tab) => tab.id);
    const folder = panes.find((pane) => tabs.includes(pane.tab) && pane.cwd)?.cwd ?? space.folder;
    return folder === path || Boolean(folder?.startsWith(`${path}/`));
  };
  return spaces.find((space) => (space.machine ?? null) === machine && isInside(space)) ?? null;
}
