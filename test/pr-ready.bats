load test_helper

# Puts a fake gh on PATH that logs each call to $GH_LOG, one argument per line,
# and answers with the contexts in $PASSED.
setup() {
	setup_repos
	export GH_LOG=$BATS_TEST_TMPDIR/gh.log
	export PASSED=$BATS_TEST_TMPDIR/passed
	touch "$GH_LOG" "$PASSED"
	cat >"$BATS_TEST_TMPDIR/stubs/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$GH_LOG"
cat "$PASSED"
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/gh"
	PATH=$BATS_TEST_DIRNAME/../claude/skills/pr-ready:$PATH
	cd "$REPO"
	git switch --quiet -c feature
	git commit --quiet --allow-empty -m "a change"
	git push --quiet --set-upstream origin feature
}

@test "sign-off puts a green status on the pushed commit for a step that ran" {
	run sign-off simplify done "No findings"

	[ "$status" -eq 0 ]
	grep -qxF "repos/{owner}/{repo}/statuses/$(git rev-parse HEAD)" "$GH_LOG"
	grep -qxF "context=signoff/simplify" "$GH_LOG"
	grep -qxF "state=success" "$GH_LOG"
	grep -qxF "description=No findings" "$GH_LOG"
}

# Green would hide it, and pending would keep `gh pr checks --watch` waiting.
@test "sign-off puts a red status with the reason for a step that was skipped" {
	run sign-off security-review skipped "Only the lockfile changed"

	[ "$status" -eq 0 ]
	grep -qxF "context=signoff/security-review" "$GH_LOG"
	grep -qxF "state=failure" "$GH_LOG"
	grep -qxF "description=Skipped: Only the lockfile changed" "$GH_LOG"
}

@test "sign-off refuses a commit that isn't the pushed one" {
	git commit --quiet --allow-empty -m "not pushed"

	run sign-off simplify done "No findings"

	[ "$status" -eq 1 ]
	[[ "$output" == *"push"* ]]
	[ ! -s "$GH_LOG" ]
}

@test "sign-off refuses an unknown step or result, or a missing description" {
	run sign-off simplfy done "No findings"
	[ "$status" -eq 2 ]
	run sign-off simplify skiped "No time"
	[ "$status" -eq 2 ]
	run sign-off simplify done
	[ "$status" -eq 2 ]

	[[ "$output" == *"usage: sign-off"* ]]
	[ ! -s "$GH_LOG" ]
}

@test "sign-off ready names the steps without a green status and leaves the PR alone" {
	printf 'signoff/simplify\nsignoff/local-checks\n' >"$PASSED"

	run sign-off ready

	[ "$status" -eq 1 ]
	[ "$output" = "not signed off: code-review security-review ui-review" ]
	grep -qxF "repos/{owner}/{repo}/commits/$(git rev-parse HEAD)/status" "$GH_LOG"
	run grep -xF "ready" "$GH_LOG"
	[ "$status" -eq 1 ]
}

@test "sign-off ready marks the PR ready when every step is signed off" {
	printf 'signoff/%s\n' simplify code-review security-review ui-review local-checks >"$PASSED"

	run sign-off ready

	[ "$status" -eq 0 ]
	[ "$(tail -2 "$GH_LOG")" = "pr
ready" ]
}
