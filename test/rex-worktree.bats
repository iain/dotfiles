load test_helper

setup() {
	setup_repos
	stub_rex
	rex_sessions Onboarding
	WORKTREE=$HOME/Code/worktrees/app/vraagbaak
}

@test "open creates a session named after the worktree, starting in it" {
	echo '{"session_id": "session:new"}' | rex_replies new

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "new vraagbaak --cwd $WORKTREE --json" "$REX_LOG"
	[ "$(last_line)" = "session:new" ]
}

@test "open finds the session the worktree already has" {
	rex_sessions Onboarding vraagbaak

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	! grep -q "^new " "$REX_LOG"
	[ "$(last_line)" = "session:vraagbaak" ]
}

# The app showing the caller's pane, not the command line clients, nor an app
# on another device looking at something else.
@test "open shows the session in the Rex app the caller works in" {
	rex_sessions Onboarding vraagbaak
	rex_replies "client ls" <<'JSON'
{"clients": [
  {"client_id": "client:cli", "info": {"kind": "cli"}},
  {"client_id": "client:mac", "info": {"kind": "app"}}
]}
JSON

	rex-worktree open "$WORKTREE"

	grep -qxF "client ls -s block:caller --json" "$REX_LOG"
	grep -qxF -- "-C client:mac do session.select session_id=session:vraagbaak" "$REX_LOG"
	! grep -q "client:cli do" "$REX_LOG"
}

@test "open --no-focus leaves the app where it is" {
	rex_sessions Onboarding vraagbaak

	run rex-worktree open --no-focus "$WORKTREE"

	[ "$status" -eq 0 ]
	[ "$(last_line)" = "session:vraagbaak" ]
	! grep -q "session.select" "$REX_LOG"
}

@test "close ends the worktree's session" {
	rex_sessions Onboarding vraagbaak

	run rex-worktree close "$WORKTREE"

	[ "$status" -eq 0 ]
	grep -qxF "kill session:vraagbaak" "$REX_LOG"
}

# worktrunk runs the same hooks from a terminal outside Rex, such as herdr.
@test "open does nothing outside Rex" {
	unset REX_BLOCK

	run rex-worktree open "$WORKTREE"

	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[ ! -e "$REX_LOG" ]
}
