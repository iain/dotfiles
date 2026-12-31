#!/usr/bin/env bats
# The status line reads Claude's JSON on stdin and prints one line. Tests
# compare the text without its colours, except the ones about colours.

setup() {
	bats_require_minimum_version 1.5.0
	HOME=$(mkdir -p "$BATS_TEST_TMPDIR/home" && cd "$BATS_TEST_TMPDIR/home" && pwd -P)
	export HOME
	unset STATUSLINE_NERDFONT COLUMNS XDG_STATE_HOME
	export GIT_CONFIG_NOSYSTEM=1
	export GIT_CONFIG_GLOBAL=$HOME/.gitconfig
	git config --global user.name Test
	git config --global user.email test@example.com
	git config --global init.defaultBranch main

	mkdir -p "$BATS_TEST_TMPDIR/stubs"
	printf '#!/bin/sh\necho m1\n' >"$BATS_TEST_TMPDIR/stubs/scutil"
	chmod +x "$BATS_TEST_TMPDIR/stubs/scutil"
	# A mise shim doesn't work without the real XDG_STATE_HOME.
	printf '#!/bin/sh\nexec /usr/bin/jq "$@"\n' >"$BATS_TEST_TMPDIR/stubs/jq"
	chmod +x "$BATS_TEST_TMPDIR/stubs/jq"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH
}

# Usage: statusline '<json>', keeping the colours.
statusline() {
	"$BATS_TEST_DIRNAME/../claude/statusline.sh" <<<"$1"
}

plain() {
	statusline "$1" | sed $'s/\033\\[[0-9;]*m//g'
}

# Usage: in_dir <directory>, as the only thing Claude reports.
in_dir() {
	jq -n --arg dir "$1" '{workspace: {current_dir: $dir}}'
}

make_repo() {
	git init --quiet "$HOME/app"
	git -C "$HOME/app" commit --quiet --allow-empty -m "first"
}

@test "shows only the host when Claude reports nothing" {
	[ "$(plain '{}')" = "m1" ]
}

@test "shows the model with its effort" {
	[ "$(plain '{"model": {"display_name": "Opus"}, "effort": {"level": "high"}}')" = "m1  Opus · high" ]
}

@test "marks the efforts that use up the limits fastest" {
	[[ "$(statusline '{"model": {"display_name": "Opus"}, "effort": {"level": "max"}}')" == *$'\033[33mOpus · max'* ]]
	[[ "$(statusline '{"model": {"display_name": "Opus"}, "effort": {"level": "high"}}')" == *$'\033[2mOpus · high'* ]]
}

@test "shortens token counts" {
	context='{"context_window": {"total_input_tokens": 121423, "context_window_size": 1000000, "used_percentage": 12.7}}'
	[ "$(plain "$context")" = "m1  121k/1M 12%" ]

	context='{"context_window": {"total_input_tokens": 1540, "context_window_size": 200000, "used_percentage": 0.8}}'
	[ "$(plain "$context")" = "m1  1.5k/200k 0%" ]
}

# Usage: context <tokens> <percentage>
context() {
	jq -n --argjson tokens "$1" --argjson pct "$2" '{context_window: {total_input_tokens: $tokens, used_percentage: $pct}}'
}

@test "warns about a large context, and one that is nearly full" {
	[[ "$(statusline "$(context 99999 10)")" == *$'\033[32m100k 10%'* ]]
	[[ "$(statusline "$(context 100000 10)")" == *$'\033[33m100k 10%'* ]]
	[[ "$(statusline "$(context 50000 80)")" == *$'\033[31m50k 80%'* ]]
}

@test "shows the cost, pull request and fast mode when there are any" {
	[ "$(plain '{"cost": {"total_cost_usd": 1.054}, "pr": {"number": 42}, "fast_mode": true}')" = 'm1  $1.05  #42  ⚡' ]
	[ "$(plain '{"cost": {"total_cost_usd": 0.001}, "fast_mode": false}')" = "m1" ]
}

@test "always shows the five-hour limit, and the weekly one from half" {
	[ "$(plain '{"rate_limits": {"five_hour": {"used_percentage": 3}, "seven_day": {"used_percentage": 49}}}')" = "m1  5h 3%" ]
	[ "$(plain '{"rate_limits": {"five_hour": {"used_percentage": 3}, "seven_day": {"used_percentage": 50}}}')" = "m1  5h 3%  7d 50%" ]
}

# Usage: five_hour_limit <percentage>
five_hour_limit() {
	jq -n --argjson pct "$1" '{rate_limits: {five_hour: {used_percentage: $pct}}}'
}

@test "colours a usage limit as it fills up" {
	[[ "$(statusline "$(five_hour_limit 49)")" == *$'\033[2m5h 49%'* ]]
	[[ "$(statusline "$(five_hour_limit 50)")" == *$'\033[33m5h 50%'* ]]
	[[ "$(statusline "$(five_hour_limit 80)")" == *$'\033[31m5h 80%'* ]]
}

@test "shows a directory outside a repository from home" {
	mkdir -p "$HOME/notes/today"

	[ "$(plain "$(in_dir "$HOME/notes/today")")" = "m1  ~/notes/today" ]
}

@test "shows a directory in a repository from its root, with the branch" {
	make_repo
	mkdir -p "$HOME/app/lib"

	[ "$(plain "$(in_dir "$HOME/app/lib")")" = "m1  app/lib  main" ]
}

@test "marks changed files, but not untracked ones" {
	make_repo
	echo one >"$HOME/app/file"
	[ "$(plain "$(in_dir "$HOME/app")")" = "m1  app  main" ]

	git -C "$HOME/app" add file
	[ "$(plain "$(in_dir "$HOME/app")")" = "m1  app  main*" ]
}

@test "counts the commits ahead of and behind the upstream" {
	make_repo
	git init --quiet --bare "$HOME/origin.git"
	git -C "$HOME/app" remote add origin "$HOME/origin.git"
	git -C "$HOME/app" commit --quiet --allow-empty -m "theirs"
	git -C "$HOME/app" push --quiet --set-upstream origin main
	git -C "$HOME/app" reset --quiet --hard HEAD~1
	git -C "$HOME/app" commit --quiet --allow-empty -m "mine"
	git -C "$HOME/app" commit --quiet --allow-empty -m "mine too"

	[ "$(plain "$(in_dir "$HOME/app")")" = "m1  app  main ↑2 ↓1" ]
}

@test "marks a worktree, naming it only when the branch doesn't" {
	make_repo
	git -C "$HOME/app" worktree add --quiet -b fix/login "$HOME/trees/fix+login"
	git -C "$HOME/app" worktree add --quiet --detach "$HOME/trees/review"

	[ "$(plain "$(in_dir "$HOME/trees/fix+login")")" = "m1  app⧉  fix/login" ]
	[ "$(plain "$(in_dir "$HOME/trees/review")")" = "m1  app⧉review  (detached)" ]
}

@test "uses Nerd Font glyphs only when the terminal has them" {
	make_repo
	export STATUSLINE_NERDFONT=1

	[ "$(plain "$(in_dir "$HOME/app")")" != "m1  app  main" ]
	[[ "$(plain "$(in_dir "$HOME/app")")" == *"main" ]]
}

@test "shortens the path and the branch to fit the terminal" {
	make_repo
	git -C "$HOME/app" switch --quiet -c feature/a-branch-with-quite-a-long-name
	mkdir -p "$HOME/app/packages/server/app/models/concerns"
	export COLUMNS=60

	line=$(plain "$(in_dir "$HOME/app/packages/server/app/models/concerns")")

	[[ "$line" == "m1  app…"*"/concerns  feature/"*"…" ]]
	[ "$(LC_ALL=en_US.UTF-8 bash -c 'echo ${#1}' _ "$line")" -le 60 ]
}

@test "leaves everything whole when it fits" {
	make_repo
	export COLUMNS=200

	[ "$(plain "$(in_dir "$HOME/app")")" = "m1  app  main" ]
}

@test "doesn't use a jq shim on PATH, which is slow" {
	printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/jq"
	chmod +x "$BATS_TEST_TMPDIR/stubs/jq"

	[ "$(plain '{"model": {"display_name": "Opus"}}')" = "m1  Opus" ]
}

# Usage: limits <five-hour percentage> <when it resets>
limits() {
	jq -n --argjson pct "$1" --argjson reset "$2" '{rate_limits: {five_hour: {used_percentage: $pct, resets_at: $reset}}}'
}

@test "saves the usage limits for the herdr app" {
	statusline '{"rate_limits": {"five_hour": {"used_percentage": 3.6, "resets_at": 2000}, "seven_day": {"used_percentage": 40, "resets_at": 9000}}}'

	[ "$(cat "$HOME/.local/state/claude-limits/5h")" = "3 2000" ]
	[ "$(cat "$HOME/.local/state/claude-limits/7d")" = "40 9000" ]
}

@test "saves the usage limits in XDG_STATE_HOME" {
	XDG_STATE_HOME=$HOME/state statusline "$(limits 3 2000)"

	[ "$(cat "$HOME/state/claude-limits/5h")" = "3 2000" ]
}

@test "saves nothing without usage limits" {
	statusline '{}'

	[ ! -e "$HOME/.local/state/claude-limits" ]
}

# An idle session keeps reporting the numbers of its last reply.
@test "an older session doesn't replace newer usage limits" {
	statusline "$(limits 30 20000)"
	statusline "$(limits 20 20000)"
	[ "$(cat "$HOME/.local/state/claude-limits/5h")" = "30 20000" ]

	statusline "$(limits 90 2000)"
	[ "$(cat "$HOME/.local/state/claude-limits/5h")" = "30 20000" ]

	statusline "$(limits 1 38000)"
	[ "$(cat "$HOME/.local/state/claude-limits/5h")" = "1 38000" ]
}
