load test_helper

setup() {
	setup_repos
}

@test "pr checks out a pull request's head in the shared worktree layout" {
	head=$(open_pull_request 7)

	cd "$REPO"
	run worktree pr 7

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/pr-7" ]
	[ "$(git -C "$HOME/Code/worktrees/app/pr-7" rev-parse HEAD)" = "$head" ]
	[ "$(git -C "$HOME/Code/worktrees/app/pr-7" branch --show-current)" = "pr-7" ]
}

# gh finds a branch's pull request through a refs/pull upstream, and nothing
# pushed from a review would be wanted on origin.
@test "pr tracks the pull request's ref and refuses to push" {
	open_pull_request 7
	cd "$REPO"
	worktree pr 7

	cd "$HOME/Code/worktrees/app/pr-7"
	[ "$(git config branch.pr-7.merge)" = "refs/pull/7/head" ]
	[ "$(git config branch.pr-7.remote)" = "origin" ]
	git config --global push.default current
	run git push
	[ "$status" -ne 0 ]
	run git ls-remote --heads "$ORIGIN" pr-7
	[ -z "$output" ]
}

@test "pr again returns the existing worktree" {
	open_pull_request 7
	cd "$REPO"
	worktree pr 7

	run worktree pr 7

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/pr-7" ]
}

@test "pr gives the review worktree a tab in Rex" {
	open_pull_request 7
	stub_rex
	rex_sessions app
	rex_windows app
	echo '{"window_id": "window:pr-7", "block_ids": ["block:pr-7"]}' | rex_replies "window new"
	cd "$REPO"

	worktree pr 7

	grep -qxF "window new -s session:app pr-7 --cwd $HOME/Code/worktrees/app/pr-7 --focus=false --json" "$REX_LOG"
}

@test "new branches from the just-fetched default branch, without an upstream" {
	newest=$(advance_origin_main)
	cd "$REPO"

	run worktree new feature/thing

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/feature-thing" ]
	cd "$HOME/Code/worktrees/app/feature-thing"
	[ "$(git branch --show-current)" = "feature/thing" ]
	[ "$(git rev-parse HEAD)" = "$newest" ]
	run git rev-parse --abbrev-ref '@{u}'
	[ "$status" -ne 0 ]
}

@test "new checks out a branch that already exists" {
	cd "$REPO"
	git branch existing
	git -C "$REPO" commit --quiet --allow-empty -m "only on main"

	run worktree new existing

	[ "$status" -eq 0 ]
	[ "$(git -C "$(last_line)" rev-parse HEAD)" = "$(git rev-parse existing)" ]
}

# The directory name ends up in pitchfork's proxy URLs, where a ticket number
# and a long title don't belong.
@test "new names the worktree's directory after the given name instead of the branch" {
	cd "$REPO"

	run worktree new iain/NFKO-123-redesign-the-vraagbaak-page "Vraagbaak redesign"

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/vraagbaak-redesign" ]
	[ "$(git -C "$(last_line)" branch --show-current)" = "iain/NFKO-123-redesign-the-vraagbaak-page" ]
}

# Capitals, dots and underscores would break pitchfork's proxy URLs.
@test "wt names a branch's worktree the way new does" {
	cd "$REPO"

	wt switch --create iain/NFKO-12_fix.v1.2 --no-cd --yes

	[ -d "$HOME/Code/worktrees/app/iain-nfko-12-fix-v1-2" ]
}

@test "new again returns the existing worktree" {
	cd "$REPO"
	worktree new feature

	run worktree new feature

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "$HOME/Code/worktrees/app/feature" ]
}

@test "--focus brings the worktree's tab to the front" {
	stub_rex
	rex_sessions app
	rex_windows app feature
	echo '{"clients": [{"client_id": "client:mac", "info": {"kind": "app"}}]}' | rex_replies "client ls"
	cd "$REPO"

	worktree new --focus feature

	grep -qxF -- "-C client:mac do session.select session_id=session:app window_id=window:feature" "$REX_LOG"
}

# Through worktrunk's hooks, which leave the app where it is: worktrees made
# this way are mostly for agents.
@test "new gives the worktree a tab in Rex named after its directory, in the background" {
	stub_rex
	rex_sessions app
	rex_windows app
	echo '{"window_id": "window:short", "block_ids": ["block:short"]}' | rex_replies "window new"
	echo '{"clients": [{"client_id": "client:mac", "info": {"kind": "app"}}]}' | rex_replies "client ls"
	cd "$REPO"

	worktree new iain/long-branch-name short
	wait_for_post_switch "$HOME/Code/worktrees/app/short"

	grep -qxF "window new -s session:app short --cwd $HOME/Code/worktrees/app/short --focus=false --json" "$REX_LOG"
	not_logged "session.select"
}

# Claude works on in the pane it's in. The sleep is for the post-switch hook,
# which runs in the background and would make the tab as well.
@test "new gives a worktree that Claude makes no tab in Rex" {
	stub_rex
	rex_sessions app
	rex_windows app
	cd "$REPO"

	CLAUDECODE=1 worktree new feature
	sleep 1

	[ -d "$HOME/Code/worktrees/app/feature" ]
	not_logged "^window new"
}

@test "rm removes a worktree and its branch when the branch has nothing of its own" {
	cd "$REPO"
	path=$(worktree new feature | tail -n 1)

	run worktree rm "$path"

	[ "$status" -eq 0 ]
	[ ! -d "$path" ]
	run git rev-parse --verify --quiet refs/heads/feature
	[ "$status" -ne 0 ]
}

@test "rm deletes a review branch that has nothing beyond its pull request" {
	open_pull_request 7
	cd "$REPO"
	path=$(worktree pr 7 | tail -n 1)

	worktree rm "$path"

	run git rev-parse --verify --quiet refs/heads/pr-7
	[ "$status" -ne 0 ]
}

@test "rm keeps a branch with commits of its own" {
	cd "$REPO"
	path=$(worktree new feature | tail -n 1)
	git -C "$path" commit --quiet --allow-empty -m "mine"

	worktree rm "$path"

	[ ! -d "$path" ]
	git rev-parse --verify --quiet refs/heads/feature
}

@test "rm closes the worktree's tab in Rex along with it" {
	cd "$REPO"
	path=$(worktree new feature | tail -n 1)
	stub_rex
	rex_sessions app
	rex_windows app feature

	run worktree rm "$path"

	[ "$status" -eq 0 ]
	eventually_logged "window close -s session:app window:feature"
}
