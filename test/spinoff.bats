load test_helper

setup() {
	setup_repos
	stub_herdr_app
	PATH=$BATS_TEST_DIRNAME/../claude/skills/spinoff:$PATH
}

@test "spinoff starts Claude on the brief in a background space for the worktree" {
	cd "$REPO"

	run spinoff iain/NFKO-123-redesign-the-vraagbaak-page vraagbaak-redesign <<<"the brief"

	[ "$status" -eq 0 ]
	worktree=$HOME/Code/worktrees/app/vraagbaak-redesign
	[ "$(last_line)" = "$worktree" ]
	[ "$(git -C "$worktree" branch --show-current)" = "iain/NFKO-123-redesign-the-vraagbaak-page" ]
	brief=$(git -C "$worktree" rev-parse --path-format=absolute --git-path spinoff-brief.md)
	[ "$(cat "$brief")" = "the brief" ]
	[ "$(cut -d' ' -f1,2 "$HERDR_LOG")" = "do space.new" ]
	[ "$(cut -d' ' -f3- "$HERDR_LOG" | jq -cS .)" = "$(jq -ncS --arg folder "$worktree" --arg task "Read $brief: it is your brief for this task." \
		'{folder: $folder, argv: ["claude"], task: $task, focus: false}')" ]
}

# Someone is at work there already, such as the Claude that called spinoff.
@test "spinoff refuses a branch that's checked out already" {
	cd "$REPO"
	git worktree add --quiet -b iain/thing "$HOME/Code/worktrees/app/thing"

	run spinoff iain/thing other <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"iain/thing is checked out already"* ]]
	[ ! -s "$HERDR_LOG" ]
	[ ! -e "$HOME/Code/worktrees/app/other" ]
}

@test "spinoff says so when herdr can't open the space" {
	cd "$REPO"
	printf '#!/bin/sh\necho "no window"\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/herdr-app"

	run spinoff iain/thing thing <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"created $HOME/Code/worktrees/app/thing, but its Claude session did not start"* ]]
	[[ "$output" == *"no window"* ]]
}

@test "spinoff refuses outside herdr, before making a worktree" {
	unset HC_TERMINAL_ID
	cd "$REPO"

	run spinoff iain/thing thing <<<"the brief"

	[ "$status" -eq 1 ]
	[[ "$output" == *"not running inside herdr"* ]]
	[ ! -e "$HOME/Code/worktrees/app/thing" ]
}
