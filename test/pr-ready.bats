load test_helper

# Puts a fake gh on PATH that logs each call to $GH_LOG, one argument per line.
# The PR's last commit is the one in $PR_HEAD; without that file there's no PR.
# $STATUSES holds "<step> <state>" lines for the statuses of any commit.
# $CI_CHECKS holds "<bucket> <name>" lines for CI's checks, and each line of
# $CI_RUNNING is a workflow that is still running the next time gh is asked.
setup() {
	setup_repos
	export GH_LOG=$BATS_TEST_TMPDIR/gh.log
	export PR_HEAD=$BATS_TEST_TMPDIR/pr-head
	export PR_STATE=OPEN
	export STATUSES=$BATS_TEST_TMPDIR/statuses
	export CI_CHECKS=$BATS_TEST_TMPDIR/ci-checks
	export CI_RUNNING=$BATS_TEST_TMPDIR/ci-running
	export SIGN_OFF_INTERVAL=0
	touch "$GH_LOG" "$STATUSES" "$CI_CHECKS" "$CI_RUNNING"
	cat >"$BATS_TEST_TMPDIR/stubs/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$GH_LOG"
command="$1 $2"
while [ $# -gt 0 ]; do
	case "$1" in
		headRefOid) cat "$PR_HEAD" || exit 1 ;;
		headRefName,state) echo "feature $PR_STATE" ;;
		--jq) format=$2 ;;
		*/status) statuses=true ;;
		*/actions/runs*) runs=true ;;
	esac
	shift
done
if [ -n "${statuses:-}" ]; then
	jq -Rn '{statuses: [inputs | split(" ") | {context: "signoff/\(.[0])", state: .[1]}]}' "$STATUSES" | jq -r "$format"
elif [ -n "${GH_DOWN:-}" ] && { [ -n "${runs:-}" ] || [ "$command" = "pr checks" ]; }; then
	echo "error connecting to api.github.com" >&2
	exit 1
elif [ -n "${runs:-}" ]; then
	head -1 "$CI_RUNNING" |
		jq -Rn '{workflow_runs: ([{name: "Done", status: "completed"}] + [inputs | {name: ., status: "in_progress"}])}' |
		jq -r "$format"
	sed 1d "$CI_RUNNING" >"$CI_RUNNING.rest"
	mv "$CI_RUNNING.rest" "$CI_RUNNING"
elif [ "$command" = "pr checks" ]; then
	echo "hint: the real gh prints hints for agents here" >&2
	if [ ! -s "$CI_CHECKS" ]; then
		echo "no checks reported on the 'feature' branch" >&2
		exit 1
	fi
	jq -Rn '[inputs | split(" ") | {bucket: .[0], name: .[1], link: "https://ci/\(.[1])"}]' "$CI_CHECKS" | jq -r "$format"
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

all_signed_off() {
	signed_off simplify code-review security-review ui-review local-checks
}

# Usage: posted <step> <state> <description>
posted() {
	tr '\n' ' ' <"$GH_LOG" | grep -qF "state=$2 -f context=signoff/$1 -f description=$3 "
}

marked_ready() {
	[ "$(tail -2 "$GH_LOG")" = "pr
ready" ]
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
	posted ready failure "not signed off: code-review security-review ui-review"
	run marked_ready
	[ "$status" -eq 1 ]
}

@test "sign-off ready marks the PR ready when every step is signed off" {
	all_signed_off

	run sign-off "$REVIEWED" ready

	[ "$status" -eq 0 ]
	posted ready success "Every step is done"
	marked_ready
}

@test "sign-off takes every step and ready in one call" {
	all_signed_off

	run sign-off "$REVIEWED" simplify done "No findings" code-review done "2 findings, both fixed" ready

	[ "$status" -eq 0 ]
	posted simplify success "No findings"
	posted code-review success "2 findings, both fixed"
	marked_ready
}

@test "sign-off posts nothing when one of several steps is wrong" {
	run sign-off "$REVIEWED" simplify done "No findings" code-reveiw done "No findings" ready
	[ "$status" -eq 2 ]
	run sign-off "$REVIEWED" ready simplify done "No findings"
	[ "$status" -eq 2 ]

	not_posted
}

# The required check may be green from an earlier sign-off of the same commit.
@test "sign-off turns ready red when a step wasn't done" {
	run sign-off "$REVIEWED" simplify done "No findings" ui-review skipped "The app doesn't start"

	[ "$status" -eq 0 ]
	posted ready failure "not signed off: ui-review"
}

@test "sign-off ready refuses while CI is running or when it failed" {
	all_signed_off
	echo "CI" >"$CI_RUNNING"
	run sign-off "$REVIEWED" ready
	[ "$status" -eq 1 ]
	posted ready failure "CI is still running: CI"

	printf '%s\n' "pass ci" "fail build" "skipping e2e" "fail signoff/ready" >"$CI_CHECKS"
	run sign-off "$REVIEWED" ready
	[ "$status" -eq 1 ]
	posted ready failure "CI failed: build"

	run marked_ready
	[ "$status" -eq 1 ]
}

@test "sign-off wait waits for CI and lists its checks" {
	printf '%s\n' "CI" "CI" >"$CI_RUNNING"
	printf '%s\n' "pass ci" "skipping e2e" "fail signoff/simplify" >"$CI_CHECKS"

	run sign-off "$REVIEWED" wait

	[ "$status" -eq 0 ]
	[ "$output" = "pass ci https://ci/ci
skipping e2e https://ci/e2e
CI passed" ]
	[ ! -s "$CI_RUNNING" ]
	not_posted
}

@test "sign-off wait fails when a check failed or was cancelled" {
	printf '%s\n' "pass ci" "cancel build" >"$CI_CHECKS"

	run sign-off "$REVIEWED" wait

	[ "$status" -eq 1 ]
	[[ "$output" == *"CI failed: build"* ]]
}

@test "sign-off wait says so when CI has no checks for the PR" {
	run sign-off "$REVIEWED" wait

	[ "$status" -eq 0 ]
	[ "$output" = "CI ran no checks" ]
}

@test "sign-off doesn't take a failing GitHub for a CI that is done" {
	export GH_DOWN=true
	all_signed_off

	run sign-off "$REVIEWED" wait
	[ "$status" -eq 1 ]
	[[ "$output" != *"CI ran no checks"* ]]
	run sign-off "$REVIEWED" ready
	[ "$status" -eq 1 ]

	not_posted
}

@test "sign-off draft turns the PR back into a draft, with the reason" {
	run sign-off "$REVIEWED" draft "CI fails on the e2e tests"

	[ "$status" -eq 0 ]
	posted ready failure "CI fails on the e2e tests"
	[ "$(tail -3 "$GH_LOG")" = "pr
ready
--undo" ]
}

@test "sign-off push pushes the branch and prints the commit" {
	git push --quiet origin HEAD~1:refs/heads/feature

	run sign-off push

	[ "$status" -eq 0 ]
	[ "$output" = "$REVIEWED" ]
	[ "$(git -C "$ORIGIN" rev-parse feature)" = "$REVIEWED" ]
}

@test "sign-off push refuses when someone else pushed to the branch" {
	git push --quiet origin HEAD:refs/heads/feature
	git clone --quiet --branch feature "$ORIGIN" "$BATS_TEST_TMPDIR/other"
	git -C "$BATS_TEST_TMPDIR/other" commit --quiet --allow-empty -m "theirs"
	git -C "$BATS_TEST_TMPDIR/other" push --quiet origin feature
	theirs=$(git -C "$ORIGIN" rev-parse feature)
	git commit --quiet --allow-empty -m "mine"

	run sign-off push

	[ "$status" -eq 1 ]
	[[ "$output" == *"commits you don't have"* ]]
	[ "$(git -C "$ORIGIN" rev-parse feature)" = "$theirs" ]
}

@test "sign-off push refuses uncommitted changes and a PR that isn't open" {
	git push --quiet origin HEAD~1:refs/heads/feature
	touch fix
	run sign-off push
	[ "$status" -eq 1 ]
	rm fix

	PR_STATE=MERGED run sign-off push
	[ "$status" -eq 1 ]
	[[ "$output" == *"isn't open"* ]]
	[ "$(git -C "$ORIGIN" rev-parse feature)" = "$(git rev-parse HEAD~1)" ]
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
