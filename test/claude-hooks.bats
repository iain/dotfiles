load test_helper

setup() {
	setup_repos
	HOOKS=$BATS_TEST_DIRNAME/../claude/hooks
}

@test "the WorktreeCreate hook prints the new worktree's path last" {
	run bash "$HOOKS/worktree-create.sh" <<<"{\"name\": \"fix+login\", \"cwd\": \"$REPO\"}"

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/fix-login" ]
	[ "$(git -C "$(last_line)" branch --show-current)" = "fix/login" ]
}

@test "the WorktreeCreate hook gives the worktree no tab in Rex" {
	stub_rex
	rex_sessions app
	rex_windows app

	bash "$HOOKS/worktree-create.sh" <<<"{\"name\": \"feature\", \"cwd\": \"$REPO\"}"
	sleep 1

	[ -d "$HOME/Code/worktrees/app/feature" ]
	not_logged "^window new"
}

@test "the WorktreeRemove hook removes the worktree and its unused branch" {
	path=$(bash "$HOOKS/worktree-create.sh" <<<"{\"name\": \"feature\", \"cwd\": \"$REPO\"}" | tail -n 1)

	bash "$HOOKS/worktree-remove.sh" <<<"{\"worktree_path\": \"$path\"}"

	[ ! -d "$path" ]
	run git -C "$REPO" rev-parse --verify --quiet refs/heads/feature
	[ "$status" -ne 0 ]
}
