# The logic of the herdr app's pull request list. Its view needs the app itself:
# `herdr-app check ~/.config/herdr-app/mods/pull-requests`.

# Prints the result of a JavaScript expression that can use the mod's functions.
# Usage: evaluate <expression> [its process.argv[1]]
evaluate() {
	node --input-type=module -e "
		import * as prs from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/pull-requests/prs.js'
		console.log(JSON.stringify($1))" -- "${2:-}"
}

# Usage: pull_request <checks, a JavaScript list> [more fields]
pull_request() {
	echo "{ number: 7, headRefName: 'iain/thing', mergeable: 'MERGEABLE', reviewRequests: { nodes: [] }, commits: { nodes: [{ commit: { statusCheckRollup: $1 && { state: 'FAILURE', contexts: { pageInfo: { hasNextPage: false }, nodes: $1 } } } }] }, ${2:-} }"
}

# Usage: check <workflow> <run number> <conclusion, empty while it runs>
check() {
	echo "{ status: '$([ -n "$3" ] && echo COMPLETED || echo IN_PROGRESS)', conclusion: '$3' || null, checkSuite: { workflowRun: { runNumber: $2, workflow: { name: '$1' } } } }"
}

@test "a pull request is ready when CI passed and nothing blocks it" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]"))")" = '{"level":"ready","reason":"CI passed"}' ]
}

@test "a pull request is blocked by failing CI, a conflict or requested changes" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 FAILURE)]"))")" = '{"level":"blocked","reason":"CI failed"}' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "mergeable: 'CONFLICTING'"))")" = '{"level":"blocked","reason":"Merge conflict"}' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "reviewDecision: 'CHANGES_REQUESTED'"))")" = '{"level":"blocked","reason":"Changes requested"}' ]
}

@test "every reason that blocks a pull request is given" {
	[ "$(evaluate "prs.status($(pull_request "[{ state: 'ERROR' }]" "mergeable: 'CONFLICTING'")).reason")" = '"CI failed, Merge conflict"' ]
}

@test "a pull request waits while CI runs" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS), $(check CI 1 "")]"))")" = '{"level":"waiting","reason":"CI is running"}' ]
}

# GitHub's own state keeps the failure, such as that of a draft whose CI ran
# again on the same commit once it was ready for review.
@test "only the newest run of each workflow counts" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 FAILURE), $(check CI 2 SUCCESS)]")).level")" = '"ready"' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 FAILURE), $(check CI 2 "")]")).level")" = '"waiting"' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check Lint 1 FAILURE), $(check CI 2 SUCCESS)]")).level")" = '"blocked"' ]
}

@test "a failed check blocks a pull request while others still run" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 FAILURE), $(check CI 1 "")]")).level")" = '"blocked"' ]
}

# The monorepo's CI fails on purpose for a draft.
@test "failed CI doesn't block a draft" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 FAILURE)]" "isDraft: true"))")" = '{"level":"unknown","reason":"CI failed"}' ]
}

@test "a pull request is busy while CI runs or when it merges automatically" {
	[ "$(evaluate "prs.isBusy($(pull_request "[$(check CI 1 "")]"))")" = true ]
	[ "$(evaluate "prs.isBusy($(pull_request "[$(check CI 1 SUCCESS)]" "autoMergeRequest: {}"))")" = true ]
	[ "$(evaluate "prs.isBusy($(pull_request "[$(check CI 1 SUCCESS)]"))")" = false ]
}

# A branch can require only the code owners, and then GitHub gives no decision.
@test "a pull request that needs approval isn't called ready" {
	owner="reviewRequests: { nodes: [{ asCodeOwner: true }] }"
	colleague="reviewRequests: { nodes: [{ asCodeOwner: false }] }"

	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "$owner"))")" = '{"level":"review","reason":"Waiting for approval"}' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "reviewDecision: 'REVIEW_REQUIRED'")).level")" = '"review"' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "$colleague")).level")" = '"ready"' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 "")]" "$owner")).level")" = '"waiting"' ]
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SUCCESS)]" "isDraft: true, $owner")).level")" = '"ready"' ]
}

@test "skipped checks count as passed" {
	[ "$(evaluate "prs.status($(pull_request "[$(check CI 1 SKIPPED), $(check CI 1 NEUTRAL)]")).level")" = '"ready"' ]
}

@test "GitHub's own state is used when not all checks were fetched" {
	pr="$(pull_request "[$(check CI 1 SUCCESS)]")"

	[ "$(evaluate "prs.status(${pr/hasNextPage: false/hasNextPage: true}).level")" = '"blocked"' ]
}

# Such as a draft that CI skips.
@test "a pull request without CI isn't called ready" {
	[ "$(evaluate "prs.status($(pull_request null))")" = '{"level":"unknown","reason":"No CI"}' ]
}

# Usage: rows <pull requests, each as [number, branch, base, more fields]>
# Prints each row as its number, how deep it is and what it's stacked on.
rows() {
	evaluate "prs.stackRows($1.map(([number, headRefName, baseRefName, more]) =>
		({ number, headRefName, baseRefName, baseRepository: { defaultBranchRef: { name: 'main' } }, ...more })))
		.map(({ pr, depth, stackedOn }) => [pr.number, depth, stackedOn])"
}

@test "without stacks, pull requests keep their order" {
	[ "$(rows "[[3, 'c', 'main'], [2, 'b', 'main']]")" = '[[3,0,null],[2,0,null]]' ]
}

@test "a stacked pull request goes under the one it's based on" {
	[ "$(rows "[[4, 'd', 'main'], [3, 'c', 'b'], [2, 'b', 'a'], [1, 'a', 'main']]")" = '[[4,0,null],[1,0,null],[2,1,"#1"],[3,2,"#2"]]' ]
}

@test "a pull request on a branch outside the list keeps its place" {
	[ "$(rows "[[3, 'c', 'elsewhere'], [2, 'b', 'main']]")" = '[[3,0,"elsewhere"],[2,0,null]]' ]
}

# A fork's branch is in another repository, so nothing here is based on it.
@test "a pull request isn't stacked on a fork's" {
	[ "$(rows "[[3, 'c', 'main'], [2, 'main', 'main', { isCrossRepository: true }]]")" = '[[3,0,null],[2,0,null]]' ]
}

@test "pull requests based on each other are still listed" {
	[ "$(rows "[[3, 'c', 'main'], [2, 'b', 'a'], [1, 'a', 'b']]")" = '[[3,0,null],[2,0,"#1"],[1,1,"#2"]]' ]
}

@test "a pull request isn't stacked on one in another repository" {
	app="{ baseRepository: { nameWithOwner: 'iain/app', defaultBranchRef: { name: 'main' } } }"
	site="{ baseRepository: { nameWithOwner: 'iain/site', defaultBranchRef: { name: 'main' } } }"

	[ "$(rows "[[3, 'c', 'b', $app], [2, 'b', 'main', $site]]")" = '[[3,0,"b"],[2,0,null]]' ]
}

@test "the list is of one repository, or of all that a search leaves" {
	[ "$(evaluate "prs.searchFor({ repository: 'iain/app' })")" = '"is:pr is:open involves:@me sort:created-desc repo:iain/app"' ]
	[ "$(evaluate "prs.searchFor({ search: '-org:work' })")" = '"is:pr is:open involves:@me sort:created-desc -org:work"' ]
}

@test "worktrees are found by their branch, without the detached ones" {
	list='worktree /code/app\nHEAD 1\nbranch refs/heads/main\n\nworktree /trees/loose\nHEAD 2\ndetached\n\nworktree /trees/thing\nHEAD 3\nbranch refs/heads/iain/thing\n'

	[ "$(evaluate "prs.worktreesByBranch('$list')")" = '{"main":"/code/app","iain/thing":"/trees/thing"}' ]
}

@test "a pull request's worktree has its branch, or the review branch of 'worktree pr'" {
	[ "$(evaluate "prs.worktreeOf($(pull_request null), { 'iain/thing': '/trees/thing' })")" = '"/trees/thing"' ]
	[ "$(evaluate "prs.worktreeOf($(pull_request null), { 'pr-7': '/trees/pr-7' })")" = '"/trees/pr-7"' ]
	[ "$(evaluate "prs.worktreeOf($(pull_request null), { main: '/code/app' })")" = null ]
}

# A fork's branch can have the name of an unrelated local one, such as main.
@test "a fork's branch isn't mistaken for a local one" {
	[ "$(evaluate "prs.worktreeOf($(pull_request null "headRefName: 'main', isCrossRepository: true"), { main: '/code/app' })")" = null ]
}

@test "a worktree's space is the one with a terminal in it, on this computer" {
	spaces="[{ id: 'remote', machine: 'm1', folder: '/trees/thing', tabs: [] }, { id: 'other', folder: '/trees/thing-two', tabs: [] }, { id: 'moved', folder: '/code/app', tabs: [{ id: 't1' }] }]"
	panes="[{ tab: 't1', cwd: '/trees/thing/src' }]"

	[ "$(evaluate "prs.spaceIn('/trees/thing', $spaces, $panes).id")" = '"moved"' ]
	[ "$(evaluate "prs.spaceIn('/trees/none', $spaces, $panes)")" = null ]
}

@test "a worktree on another machine only has spaces on that machine" {
	spaces="[{ id: 'here', machine: null, folder: '/trees/thing', tabs: [] }, { id: 'there', machine: 'm1', folder: '/trees/thing', tabs: [] }]"

	[ "$(evaluate "prs.spaceIn('/trees/thing', $spaces, [], 'm1').id")" = '"there"' ]
	[ "$(evaluate "prs.spaceIn('/trees/thing', $spaces, []).id")" = '"here"' ]
}

@test "checkouts are found by the GitHub repository of their origin" {
	list='checkout /code/app\norigin git@github.com:Iain/app.git\nworktree /code/app\nHEAD 1\nbranch refs/heads/main\n\nworktree /trees/thing\nHEAD 2\nbranch refs/heads/thing\n\ncheckout /code/site\norigin https://github.com/iain/site\nworktree /code/site\nHEAD 3\ndetached\n\n'

	[ "$(evaluate "prs.checkoutsByRepository('$list')")" = '{"iain/app":{"folder":"/code/app","worktrees":{"main":"/code/app","thing":"/trees/thing"}},"iain/site":{"folder":"/code/site","worktrees":{}}}' ]
}

@test "checkouts without an origin on GitHub are left out" {
	[ "$(evaluate "prs.checkoutsByRepository('checkout /code/local\norigin \nworktree /code/local\nbranch refs/heads/main\n\ncheckout /code/lab\norigin git@gitlab.com:iain/lab.git\n')")" = '{}' ]
	[ "$(evaluate "prs.checkoutsByRepository('')")" = '{}' ]
}

# Runs the script the list runs, on real repositories.
@test "the checkouts of a folder are listed with their worktrees" {
	code="$BATS_TEST_TMPDIR/Code"
	git init --quiet --initial-branch=main "$code/app"
	git -C "$code/app" remote add origin git@github.com:iain/app.git
	mkdir "$code/not a repository"

	sh -c "$(evaluate "prs.LIST_CHECKOUTS" | jq -r .)" sh "$code" >"$BATS_TEST_TMPDIR/list"
	HOME="$BATS_TEST_TMPDIR" sh -c "$(evaluate "prs.LIST_CHECKOUTS" | jq -r .)" sh "~/Code" >"$BATS_TEST_TMPDIR/list-from-home"

	[ "$(evaluate "Object.keys(prs.checkoutsByRepository(process.argv[1]))" "$(cat "$BATS_TEST_TMPDIR/list")")" = '["iain/app"]' ]
	diff "$BATS_TEST_TMPDIR/list" "$BATS_TEST_TMPDIR/list-from-home"
}
