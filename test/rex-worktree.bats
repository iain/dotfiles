load test_helper
bats_require_minimum_version 1.5.0

setup() {
	setup_repos
	stub_rex
	WORKTREE=$HOME/Code/worktrees/app/vraagbaak
	git -C "$REPO" worktree add --quiet -b iain/vraagbaak "$WORKTREE"
}

@test "open adds a tab named after the worktree to its repo's session" {
	rex_sessions Onboarding app
	rex_windows
	echo '{"window_id": "window:new", "block_ids": ["block:new"]}' | rex_replies "window new"

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "window new -s session:app vraagbaak --cwd $WORKTREE --focus=false --json" "$REX_LOG"
	[ "$(last_line)" = "block:new" ]
}

@test "open first creates the repo's session, in the main checkout" {
	rex_sessions Onboarding
	rex_windows
	echo '{"session_id": "session:app-new"}' | rex_replies new
	echo '{"window_id": "window:new", "block_ids": ["block:new"]}' | rex_replies "window new"

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "new app --window app --cwd $REPO --json" "$REX_LOG"
	grep -qxF "window new -s session:app-new vraagbaak --cwd $WORKTREE --focus=false --json" "$REX_LOG"
}

# Its first tab can be a worktree's, once the original was closed.
@test "open of the main checkout finds the tab named after it" {
	rex_sessions Onboarding app
	rex_windows vraagbaak app

	run rex-worktree open "$REPO"

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "block:app" ]
}

@test "open finds the tab the worktree already has" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	not_logged "^window new"
	grep -qxF "window ls -s session:app --json" "$REX_LOG"
	[ "$(last_line)" = "block:vraagbaak" ]
}

@test "open uses the session of a long-running worktree" {
	rex_sessions Onboarding app app/vraagbaak
	rex_windows shell

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	not_logged "^window new"
	grep -qxF "window ls -s session:app/vraagbaak --json" "$REX_LOG"
	[ "$(last_line)" = "block:shell" ]
}

# The app showing the caller's pane, not the command line clients, nor an app
# on another device looking at something else.
@test "open shows the worktree's tab in the Rex app the caller works in" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	rex_replies "client ls" <<'JSON'
{"clients": [
  {"client_id": "client:cli", "info": {"kind": "cli"}},
  {"client_id": "client:mac", "info": {"kind": "app"}}
]}
JSON

	rex-worktree open "$WORKTREE"

	grep -qxF "client ls -s block:caller --json" "$REX_LOG"
	grep -qxF -- "-C client:mac do session.select session_id=session:app window_id=window:vraagbaak" "$REX_LOG"
	not_logged "client:cli do"
}

@test "open --no-focus leaves the app where it is" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak

	run rex-worktree open --no-focus "$WORKTREE"

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "block:vraagbaak" ]
	not_logged "session.select"
}

@test "open of the main checkout creates the repo's session, without a tab for it" {
	rex_sessions Onboarding
	rex_windows shell
	echo '{"session_id": "session:app-new"}' | rex_replies new

	run rex-worktree open "$REPO"

	[ "$status" -eq 0 ]
	grep -qxF "new app --window app --cwd $REPO --json" "$REX_LOG"
	not_logged "^window new"
	[ "$(last_line)" = "block:shell" ]
}

# worktrunk's post-remove hook runs once the directory is gone.
@test "close closes the tab of a removed worktree" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	git -C "$REPO" worktree remove "$WORKTREE"

	run rex-worktree close "$WORKTREE" "$REPO"

	[ "$status" -eq 0 ]
	grep -qxF "window close -s session:app window:vraagbaak" "$REX_LOG"
}

@test "close ends the session of a long-running worktree" {
	rex_sessions Onboarding app app/vraagbaak
	rex_windows app
	git -C "$REPO" worktree remove "$WORKTREE"

	run rex-worktree close "$WORKTREE" "$REPO"

	[ "$status" -eq 0 ]
	grep -qxF "kill session:app/vraagbaak" "$REX_LOG"
	not_logged "^window close"
}

# Such as from git-cleanup in another terminal: the tab would stay, in a
# directory that's gone.
@test "close closes the tab when run outside Rex too" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	unset REX_BLOCK
	git -C "$REPO" worktree remove "$WORKTREE"

	run rex-worktree close "$WORKTREE" "$REPO"

	[ "$status" -eq 0 ]
	grep -qxF "window close -s session:app window:vraagbaak" "$REX_LOG"
}

# Such as another repo's session, as names repeat across repos.
@test "close leaves alone a session that only shares the worktree's name" {
	rex_sessions Onboarding app vraagbaak
	rex_windows app vraagbaak
	git -C "$REPO" worktree remove "$WORKTREE"

	run rex-worktree close "$WORKTREE" "$REPO"

	[ "$status" -eq 0 ]
	not_logged "^kill"
	grep -qxF "window close -s session:app window:vraagbaak" "$REX_LOG"
}

# The tab moves with whatever runs in it, such as a Claude session.
@test "promote moves the worktree's tab into a session of its own" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	echo '{"session_id": "session:app/vraagbaak", "initial_windows": [{"window_id": "window:initial", "block_ids": ["block:initial"]}]}' | rex_replies new

	run rex-worktree promote "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "new app/vraagbaak --window vraagbaak --cwd $WORKTREE --json" "$REX_LOG"
	grep -qxF "window move -s session:app window:vraagbaak --to session:app/vraagbaak" "$REX_LOG"
	grep -qxF "window close -s session:app/vraagbaak window:initial" "$REX_LOG"
}

@test "promote gives a worktree without a tab a session of its own" {
	rex_sessions Onboarding app
	rex_windows app
	echo '{"session_id": "session:app/vraagbaak", "initial_windows": [{"window_id": "window:initial", "block_ids": ["block:initial"]}]}' | rex_replies new

	run rex-worktree promote "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "new app/vraagbaak --window vraagbaak --cwd $WORKTREE --json" "$REX_LOG"
	not_logged "^window move"
	not_logged "^window close"
}

@test "promote shows the worktree in its new session" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	echo '{"session_id": "session:app/vraagbaak", "initial_windows": [{"window_id": "window:initial", "block_ids": ["block:initial"]}]}' | rex_replies new
	echo '{"clients": [{"client_id": "client:mac", "info": {"kind": "app"}}]}' | rex_replies "client ls"

	run rex-worktree promote "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF -- "-C client:mac do session.select session_id=session:app/vraagbaak window_id=window:vraagbaak" "$REX_LOG"
}

@test "promote leaves a long-running worktree's session as it is" {
	rex_sessions Onboarding app app/vraagbaak
	rex_windows shell

	run rex-worktree promote "$WORKTREE"

	[ "$status" -eq 0 ]
	not_logged "^new "
	not_logged "^window move"
}

@test "promote without a path promotes the worktree it runs in" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	echo '{"session_id": "session:app/vraagbaak", "initial_windows": [{"window_id": "window:initial", "block_ids": ["block:initial"]}]}' | rex_replies new
	mkdir -p "$WORKTREE/sub"
	cd "$WORKTREE/sub"

	run rex-worktree promote

	[ "$status" -eq 0 ]
	grep -qxF "new app/vraagbaak --window vraagbaak --cwd $WORKTREE --json" "$REX_LOG"
}

# worktrunk runs the same hooks from a terminal outside Rex.
@test "rex-worktree does nothing outside Rex" {
	unset REX_BLOCK

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[ ! -e "$REX_LOG" ]
}

# The app only takes actions with Remote Control on in its settings.
@test "promote still succeeds when the app won't show the worktree" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	echo '{"session_id": "session:app/vraagbaak", "initial_windows": [{"window_id": "window:initial", "block_ids": ["block:initial"]}]}' | rex_replies new
	echo '{"clients": [{"client_id": "client:mac", "info": {"kind": "app"}}]}' | rex_replies "client ls"
	export REX_REFUSE=session.select

	run rex-worktree promote "$WORKTREE"

	[ "$status" -eq 0 ]
	[[ "$output" == *"Remote Control"* ]]
}

# How bin/worktree keeps worktrunk's post-switch hook from bringing a
# worktree made for an agent to the front.
@test "open leaves the app where it is when REX_WORKTREE_FOCUS is 0" {
	rex_sessions Onboarding app
	rex_windows app vraagbaak
	echo '{"clients": [{"client_id": "client:mac", "info": {"kind": "app"}}]}' | rex_replies "client ls"

	REX_WORKTREE_FOCUS=0 run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	not_logged "session.select"
}

# worktrunk's pre-start hook runs it, and a failing hook fails `wt switch
# --create` after the worktree was already made.
@test "open warns but succeeds, printing no terminal, when Rex can't make the tab" {
	rex_sessions Onboarding app
	rex_windows app
	export REX_REFUSE="window new"

	run --separate-stderr rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[[ "$stderr" == *"rex-worktree: could not give $WORKTREE a place in Rex"* ]]
}
