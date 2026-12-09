load test_helper

setup() {
	setup_repos
	stub_rex
	rex_sessions app
	rex_windows app
	echo '{"window_id": "window:vraagbaak-redesign", "block_ids": ["block:vraagbaak-redesign"]}' | rex_replies "window new"
	PATH=$BATS_TEST_DIRNAME/../claude/skills/spinoff:$PATH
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
	grep -qxF "send -b block:vraagbaak-redesign claude 'Read $brief: it is your brief for this task.'" "$REX_LOG"
	grep -qxF "send-key -b block:vraagbaak-redesign enter" "$REX_LOG"
}

@test "spinoff refuses outside Rex, before making a worktree" {
	unset REX_BLOCK
	cd "$REPO"

	run spinoff iain/thing thing <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"not running inside Rex"* ]]
	[ ! -e "$HOME/Code/worktrees/app/thing" ]
}
