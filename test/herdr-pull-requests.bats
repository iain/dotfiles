# The logic of the herdr app's pull request list. Its view needs the app itself:
# `herdr-app check ~/.config/herdr-app/mods/pull-requests`.

# macOS's bash 3.2 expands the braces of { a, b } in "$(evaluate "…")", quoted or not.
set +o braceexpand

# Prints the result of a JavaScript expression that can use the mod's functions.
# Usage: evaluate <expression> [its process.argv[1]]
# In "$(evaluate "…")", macOS's bash 3.2 expands braces with a comma, such as
# { a, b }, so put those in a variable first.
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
	list='checkout /trees/thing\norigin git@github.com:Iain/app.git\nworktree /code/app\nHEAD 1\nbranch refs/heads/main\n\nworktree /trees/thing\nHEAD 2\nbranch refs/heads/thing\n\ncheckout /code/site\norigin https://github.com/iain/site\nworktree /code/site\nHEAD 3\ndetached\n\n'

	[ "$(evaluate "prs.checkoutsIn('$list', 'm1', ['/trees/thing'])")" = '[{"repository":"iain/app","machine":"m1","folder":"/code/app","open":true,"worktrees":{"main":"/code/app","thing":"/trees/thing"}},{"repository":"iain/site","machine":"m1","folder":"/code/site","open":false,"worktrees":{}}]' ]
}

@test "a checkout found from several of its folders is listed once" {
	worktrees='worktree /code/app\nbranch refs/heads/main\n\nworktree /trees/thing\nbranch refs/heads/thing\n\n'
	list="checkout /trees/thing\norigin git@github.com:iain/app.git\n${worktrees}checkout /code/app\norigin git@github.com:iain/app.git\n${worktrees}"

	[ "$(evaluate "prs.checkoutsIn('$list', null, ['/trees/thing']).map((checkout) => [checkout.folder, checkout.open])")" = '[["/code/app",true]]' ]
}

@test "checkouts without an origin on GitHub are left out" {
	[ "$(evaluate "prs.checkoutsIn('checkout /code/local\norigin \nworktree /code/local\nbranch refs/heads/main\n\ncheckout /code/lab\norigin git@gitlab.com:iain/lab.git\nworktree /code/lab\n', null, [])")" = '[]' ]
	[ "$(evaluate "prs.checkoutsIn('', null, [])")" = '[]' ]
}

# Usage: list_checkouts <folder with checkouts, or empty> [folder in a checkout]...
# Runs the script the list runs, and prints the main folders it finds.
list_checkouts() {
	list="$(sh -c "$(evaluate "prs.LIST_CHECKOUTS" | jq -r .)" sh "$@")" || return
	evaluate "prs.checkoutsIn(process.argv[1], null, []).map(({ folder }) => folder)" "$list"
}

make_checkout() {
	git init --quiet --initial-branch=main "$1"
	git -C "$1" remote add origin git@github.com:iain/app.git
}

@test "the checkouts directly in a folder are listed" {
	code="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/Code"
	make_checkout "$code/app"
	mkdir "$code/not a repository"

	[ "$(list_checkouts "$code")" = "[\"$code/app\"]" ]
	[ "$(HOME="$BATS_TEST_TMPDIR" list_checkouts "~/Code")" = "[\"$code/app\"]" ]
}

@test "a checkout is found from any folder in it or its worktrees" {
	code="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
	make_checkout "$code/my app"
	git -C "$code/my app" -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit --quiet --allow-empty -m Start
	git -C "$code/my app" worktree add --quiet -b thing "$code/thing"
	mkdir "$code/thing/src" "$code/empty"

	[ "$(list_checkouts "" "$code/thing/src")" = "[\"$code/my app\"]" ]
	[ "$(list_checkouts "" "$code/gone" "$code/empty")" = '[]' ]
}

@test "a machine's checkouts are looked for in its spaces" {
	spaces="[{ machine: null, folder: '/code/app', tabs: [{ id: 't1' }] }, { machine: null, folder: '/code/app', tabs: [] }, { machine: null, folder: '', tabs: [] }, { machine: 'm1', folder: '/code/site', tabs: [] }]"
	panes="[{ tab: 't1', cwd: '/trees/thing' }]"

	[ "$(evaluate "prs.openFolders(null, $spaces, $panes)")" = '["/trees/thing","/code/app"]' ]
	[ "$(evaluate "prs.openFolders('m1', $spaces, $panes)")" = '["/code/site"]' ]
}

# Usage: remember <remembered> <found> <machines that were read>
remember() {
	evaluate "prs.remember($1, $2, $3).map(({ machine, folder }) => [machine, folder])"
}

@test "an open checkout is remembered first, also once its space is closed" {
	app="{ machine: null, folder: '/app' }"
	site="{ machine: null, folder: '/site' }"

	site_open="[{ ...$site, open: true }, { ...$app, open: false }]"
	both_closed="[{ ...$app, open: false }, { ...$site, open: false }]"

	[ "$(remember "[$app]" "$site_open" "[null]")" = '[[null,"/site"],[null,"/app"]]' ]
	[ "$(remember "[$site, $app]" "$both_closed" "[null]")" = '[[null,"/site"],[null,"/app"]]' ]
}

@test "only what's needed to find a checkout again is remembered" {
	found="[{ repository: 'iain/app', machine: 'm1', folder: '/app', open: true, worktrees: {} }]"

	[ "$(evaluate "prs.remember([], $found, ['m1'])")" = '[{"machine":"m1","folder":"/app"}]' ]
}

@test "a checkout that was never open isn't remembered" {
	found="[{ machine: null, folder: '/app', open: false }]"

	[ "$(remember "[]" "$found" "[null]")" = '[]' ]
}

@test "a checkout is forgotten once it's gone, but not while its machine is away" {
	remembered="[{ machine: null, folder: '/app' }, { machine: 'm1', folder: '/app' }]"

	[ "$(remember "$remembered" "[]" "[null]")" = '[["m1","/app"]]' ]
	[ "$(remember "$remembered" "[]" "[null, 'm1']")" = '[]' ]
}

@test "checkouts are in the order they're remembered, and then the others" {
	found="[{ machine: null, folder: '/other' }, { machine: null, folder: '/app' }, { machine: 'm1', folder: '/app' }]"
	remembered="[{ machine: 'm1', folder: '/app' }, { machine: 'm2', folder: '/app' }, { machine: null, folder: '/app' }]"

	[ "$(evaluate "prs.inOrder($found, $remembered).map((checkout) => [checkout.machine, checkout.folder])")" = '[["m1","/app"],[null,"/app"],[null,"/other"]]' ]
}

# Usage: place <checkouts, each as [machine, branches with a worktree]> <machine with a space for it, or null> [preferred machine]
# Prints the machine of the chosen place and its worktree.
place() {
	evaluate "[prs.placeOf(
		{ ...$(pull_request null), baseRepository: { nameWithOwner: 'Iain/app' } },
		$1.map(([machine, branches, repository = 'iain/app']) => ({ repository, machine, folder: '/app', worktrees: Object.fromEntries(branches.map((branch) => [branch, '/trees/' + branch])) })),
		(worktree, machine) => machine === $2,
		${3:-undefined},
	)].map((place) => place && [place.checkout.machine, place.worktree])[0]"
}

@test "a pull request's place is an open worktree, or else one on this computer" {
	[ "$(place "[[null, ['iain/thing']], ['m1', ['iain/thing']]]" "'m1'")" = '["m1","/trees/iain/thing"]' ]
	[ "$(place "[['m1', ['iain/thing']], [null, ['iain/thing']]]" "'m2'")" = '[null,"/trees/iain/thing"]' ]
	[ "$(place "[[null, []], ['m1', ['iain/thing']]]" "'m2'")" = '["m1","/trees/iain/thing"]' ]
}

@test "without a worktree, its place is a checkout on this computer, or else the first" {
	[ "$(place "[['m1', []], [null, []]]" "'m1'")" = '[null,null]' ]
	[ "$(place "[['m2', []], ['m1', []]]" "'m1'")" = '["m2",null]' ]
}

@test "without a worktree, a checkout on the preferred machine goes first" {
	[ "$(place "[[null, []], ['m2', []], ['m1', []]]" null "'m1'")" = '["m1",null]' ]
	[ "$(place "[['m2', []], [null, []]]" null "'m1'")" = '[null,null]' ]
	[ "$(place "[[null, ['iain/thing']], ['m1', []]]" "'m2'" "'m1'")" = '[null,"/trees/iain/thing"]' ]
}

@test "without a checkout of its repository, a pull request has no place" {
	[ "$(place "[[null, ['iain/thing'], 'iain/site']]" null)" = null ]
}
