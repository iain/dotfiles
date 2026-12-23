load test_helper

# Puts a fake gh on PATH that logs each call to $GH_LOG, one argument per line.
# The PR's last commit is the one in $PR_HEAD; without that file there's no PR.
# $STATUSES holds "<step> <state>" lines for the statuses of any commit.
setup() {
	setup_repos
	export GH_LOG=$BATS_TEST_TMPDIR/gh.log
	export PR_HEAD=$BATS_TEST_TMPDIR/pr-head
	export STATUSES=$BATS_TEST_TMPDIR/statuses
	touch "$GH_LOG" "$STATUSES"
	cat >"$BATS_TEST_TMPDIR/stubs/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$GH_LOG"
while [ $# -gt 0 ]; do
	case "$1" in
		headRefOid) cat "$PR_HEAD" || exit 1 ;;
		--jq) format=$2 ;;
		*/status) statuses=true ;;
	esac
	shift
done
if [ -n "${statuses:-}" ]; then
	jq -Rn '{statuses: [inputs | split(" ") | {context: "signoff/\(.[0])", state: .[1]}]}' "$STATUSES" | jq -r "$format"
fi
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/gh"
	PATH=$BATS_TEST_DIRNAME/../claude/skills/pr-ready:$PATH
	cd "$REPO"
	git switch --quiet -c feature
	git commit --quiet --allow-empty -m "a change"
	REVIEWED=$(git rev-parse HEAD)
	echo "$REVIEWED" >"$PR_HEAD"
}

push_from_elsewhere() {
	git commit --quiet --allow-empty -m "not reviewed"
	git rev-parse HEAD >"$PR_HEAD"
	git reset --quiet --hard HEAD~1
}

not_posted() {
	run grep -F "/statuses/" "$GH_LOG"
	[ "$status" -eq 1 ]
}

signed_off() {
	printf '%s success\n' "$@" >"$STATUSES"
}

@test "sign-off puts a green status on the pushed commit for a step that ran" {
	run sign-off "$REVIEWED" simplify done "No findings"

	[ "$status" -eq 0 ]
	grep -qxF "repos/{owner}/{repo}/statuses/$(git rev-parse HEAD)" "$GH_LOG"
	grep -qxF "context=signoff/simplify" "$GH_LOG"
	grep -qxF "state=success" "$GH_LOG"
	grep -qxF "description=No findings" "$GH_LOG"
}

# Green would hide it, and pending would keep `gh pr checks --watch` waiting.
@test "sign-off puts a red status with the reason for a step that was skipped" {
	run sign-off "$REVIEWED" security-review skipped "Only the lockfile changed"

	[ "$status" -eq 0 ]
	grep -qxF "context=signoff/security-review" "$GH_LOG"
	grep -qxF "state=failure" "$GH_LOG"
	grep -qxF "description=Skipped: Only the lockfile changed" "$GH_LOG"
}

@test "sign-off refuses a commit that isn't pushed" {
	git commit --quiet --allow-empty -m "not pushed"
	REVIEWED=$(git rev-parse HEAD)

	run sign-off "$REVIEWED" simplify done "No findings"

	[ "$status" -eq 1 ]
	[[ "$output" == *"isn't the last commit of the PR"* ]]
	not_posted
}

@test "sign-off refuses an unknown step or result, or a missing description" {
	run sign-off "$REVIEWED" simplfy done "No findings"
	[ "$status" -eq 2 ]
	run sign-off "$REVIEWED" simplify skiped "No time"
	[ "$status" -eq 2 ]
	run sign-off "$REVIEWED" simplify done
	[ "$status" -eq 2 ]

	[[ "$output" == *"usage: sign-off"* ]]
	[ ! -s "$GH_LOG" ]
}

@test "sign-off ready names the steps without a green status and leaves the PR alone" {
	signed_off simplify local-checks
	echo "ui-review failure" >>"$STATUSES"

	run sign-off "$REVIEWED" ready

	[ "$status" -eq 1 ]
	[ "$output" = "not signed off: code-review security-review ui-review" ]
	grep -qxF "repos/{owner}/{repo}/commits/$(git rev-parse HEAD)/status" "$GH_LOG"
	run grep -xF "ready" "$GH_LOG"
	[ "$status" -eq 1 ]
}

@test "sign-off ready marks the PR ready when every step is signed off" {
	signed_off simplify code-review security-review ui-review local-checks

	run sign-off "$REVIEWED" ready

	[ "$status" -eq 0 ]
	[ "$(tail -2 "$GH_LOG")" = "pr
ready" ]
}

@test "sign-off refuses a branch without a PR" {
	rm "$PR_HEAD"

	run sign-off "$REVIEWED" simplify done "No findings"

	[ "$status" -ne 0 ]
	not_posted
}

@test "sign-off refuses when changes aren't committed" {
	touch fix

	run sign-off "$REVIEWED" local-checks done "All pass"

	[ "$status" -eq 1 ]
	[[ "$output" == *"commit"* ]]
	not_posted
}

@test "sign-off puts a red status for a step that failed" {
	run sign-off "$REVIEWED" local-checks failed "1 spec fails"

	[ "$status" -eq 0 ]
	grep -qxF "state=failure" "$GH_LOG"
	grep -qxF "description=1 spec fails" "$GH_LOG"
}

@test "sign-off refuses several steps in one argument" {
	run sign-off "$REVIEWED" "simplify code-review" done "No findings"

	[ "$status" -eq 2 ]
	not_posted
}

@test "sign-off refuses a description that is too long for GitHub" {
	run sign-off "$REVIEWED" simplify skipped "$(printf '%0132d' 0)"

	[ "$status" -eq 1 ]
	[[ "$output" == *"140"* ]]
	not_posted
}

# While waiting for CI, someone else can push
@test "sign-off refuses the reviewed commit when the PR has a newer one" {
	push_from_elsewhere
	signed_off simplify code-review security-review ui-review local-checks

	run sign-off "$REVIEWED" simplify done "No findings"
	[ "$status" -eq 1 ]
	run sign-off "$REVIEWED" ready
	[ "$status" -eq 1 ]

	[[ "$output" == *"isn't the last commit of the PR"* ]]
	not_posted
}

@test "sign-off refuses when a newer commit isn't pushed" {
	git commit --quiet --allow-empty -m "a fix that isn't pushed"

	run sign-off "$REVIEWED" local-checks done "All pass"

	[ "$status" -eq 1 ]
	[[ "$output" == *"push"* ]]
	not_posted
}
