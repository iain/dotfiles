load test_helper

setup() {
	setup_repos
	stub_rex
	rex_sessions app
	rex_windows app
	echo '{"window_id": "window:vraagbaak-redesign", "block_ids": ["block:vraagbaak-redesign"]}' | rex_replies "window new"
	PATH=$BATS_TEST_DIRNAME/../claude/skills/spinoff:$PATH
	# Claude runs it, and wt's hooks make no tab then: spinoff does.
	export CLAUDECODE=1
}

# The tab's shell stays when Claude exits, so the worktree is still at hand.
@test "spinoff starts Claude on the brief in the worktree's tab, named after the given name" {
	cd "$REPO"

	run spinoff iain/NFKO-123-redesign-the-vraagbaak-page vraagbaak-redesign <<<"the brief"

	[ "$status" -eq 0 ]
	worktree=$HOME/Code/worktrees/app/vraagbaak-redesign
	[ "$(last_line)" = "$worktree" ]
	[ "$(git -C "$worktree" branch --show-current)" = "iain/NFKO-123-redesign-the-vraagbaak-page" ]
	brief=$(git -C "$worktree" rev-parse --path-format=absolute --git-path spinoff-brief.md)
	[ "$(cat "$brief")" = "the brief" ]
	grep -qxF "send -s block:vraagbaak-redesign -b block:vraagbaak-redesign claude 'Read $brief: it is your brief for this task.'" "$REX_LOG"
	grep -qxF "send-key -s block:vraagbaak-redesign -b block:vraagbaak-redesign enter" "$REX_LOG"
}

# Its tab runs something already, such as the Claude that called spinoff, and
# the prompt would be typed into that.
@test "spinoff refuses a branch that's checked out already" {
	cd "$REPO"
	git worktree add --quiet -b iain/thing "$HOME/Code/worktrees/app/thing"

	run spinoff iain/thing other <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"iain/thing is checked out already"* ]]
	not_logged "^send"
	[ ! -e "$HOME/Code/worktrees/app/other" ]
}

@test "spinoff says so when Rex can't give the worktree a tab" {
	cd "$REPO"
	export REX_REFUSE="window new"

	run spinoff iain/thing thing <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"created $HOME/Code/worktrees/app/thing, but its Claude session did not start"* ]]
	not_logged "^send"
}

@test "spinoff refuses outside Rex, before making a worktree" {
	unset REX_BLOCK
	cd "$REPO"

	run spinoff iain/thing thing <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"not running inside Rex"* ]]
	[ ! -e "$HOME/Code/worktrees/app/thing" ]
}
