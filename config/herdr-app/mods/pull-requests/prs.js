// What the pull request list knows about pull requests and worktrees, without
// anything from herdr, so it can be tested outside the app.

export function status(pr) {
  const ci = pr.commits.nodes[0]?.commit.statusCheckRollup?.state;
  const blockers = [];
  if (ci === "FAILURE" || ci === "ERROR") blockers.push("CI failed");
  if (pr.mergeable === "CONFLICTING") blockers.push("Merge conflict");
  if (pr.reviewDecision === "CHANGES_REQUESTED") blockers.push("Changes requested");

  if (blockers.length > 0) {
    return { level: "blocked", reason: blockers.join(", ") };
  } else if (ci === "SUCCESS") {
    return { level: "ready", reason: "CI passed" };
  } else if (ci) {
    return { level: "waiting", reason: "CI is running" };
  } else {
    return { level: "unknown", reason: "No CI" };
  }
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
export function spaceIn(path, spaces, panes) {
  const isInside = (space) => {
    const tabs = space.tabs.map((tab) => tab.id);
    const folder = panes.find((pane) => tabs.includes(pane.tab) && pane.cwd)?.cwd ?? space.folder;
    return folder === path || Boolean(folder?.startsWith(`${path}/`));
  };
  return spaces.find((space) => !space.machine && isInside(space)) ?? null;
}
