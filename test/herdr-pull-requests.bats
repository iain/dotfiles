# The logic of the herdr app's pull request list. Its view needs the app itself:
# `herdr-app check ~/.config/herdr-app/mods/pull-requests`.

# Prints the result of a JavaScript expression that can use the mod's functions.
evaluate() {
	node --input-type=module -e "
		import * as prs from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/pull-requests/prs.js'
		console.log(JSON.stringify($1))"
}

# Usage: pull_request <ci state or null> [more fields]
pull_request() {
	echo "{ number: 7, headRefName: 'iain/thing', mergeable: 'MERGEABLE', commits: { nodes: [{ commit: { statusCheckRollup: $1 && { state: $1 } } }] }, ${2:-} }"
}

@test "a pull request is ready when CI passed and nothing blocks it" {
	[ "$(evaluate "prs.status($(pull_request "'SUCCESS'"))")" = '{"level":"ready","reason":"CI passed"}' ]
}

@test "a pull request is blocked by failing CI, a conflict or requested changes" {
	[ "$(evaluate "prs.status($(pull_request "'FAILURE'"))")" = '{"level":"blocked","reason":"CI failed"}' ]
	[ "$(evaluate "prs.status($(pull_request "'SUCCESS'" "mergeable: 'CONFLICTING'"))")" = '{"level":"blocked","reason":"Merge conflict"}' ]
	[ "$(evaluate "prs.status($(pull_request "'SUCCESS'" "reviewDecision: 'CHANGES_REQUESTED'"))")" = '{"level":"blocked","reason":"Changes requested"}' ]
}

@test "every reason that blocks a pull request is given" {
	[ "$(evaluate "prs.status($(pull_request "'ERROR'" "mergeable: 'CONFLICTING'")).reason")" = '"CI failed, Merge conflict"' ]
}

@test "a pull request waits while CI runs" {
	[ "$(evaluate "prs.status($(pull_request "'PENDING'"))")" = '{"level":"waiting","reason":"CI is running"}' ]
}

# Such as a draft that CI skips.
@test "a pull request without CI isn't called ready" {
	[ "$(evaluate "prs.status($(pull_request null))")" = '{"level":"unknown","reason":"No CI"}' ]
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
