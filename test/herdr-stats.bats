# The logic of the herdr app's row with this Mac's CPU and memory, and Claude's
# usage limits. Its view needs the app itself:
# `herdr-app check ~/.config/herdr-app/mods/stats`.

setup() {
	export TZ=UTC
	sample='@cpu\n      cpu    load average\n us sy id   1m   5m   15m\n  7  5 88  1.0 2.0 3.0\n 21 17 62  1.0 2.0 3.0\n@memory 51539607552 1\nMach Virtual Memory Statistics: (page size of 16384 bytes)\nPages wired down:                          1000000.\nPages purgeable:                              12563.\nAnonymous pages:                            500000.\nPages occupied by compressor:               400000.\n@limit 5h 5000 32 9000\n@limit 7d 5000 81 90000\n'
}

# Prints the result of a JavaScript expression that can use the mod's functions.
# In "$(evaluate "…")", macOS's bash 3.2 expands braces with a comma.
evaluate() {
	node --input-type=module -e "
		import * as stats from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/stats/stats.js'
		console.log(JSON.stringify($1))"
}

# Usage: meters <field> [now] [sample]
meters() {
	evaluate "stats.meters('${3-$sample}', ${2:-6000}).map((meter) => meter.$1)"
}

@test "shows the CPU, the memory and Claude's limits" {
	[ "$(meters name)" = '["cpu","memory","5h","7d"]' ]
	[ "$(meters percent)" = '[38,60,32,81]' ]
}

@test "the hints say more" {
	[ "$(meters hint)" = '["CPU: 38%","Memory: 60%, 29 of 48 GB, normal pressure","Claude, 5 hours: 32%, resets at 02:30","Claude, 7 days: 81%, resets on Fri 2 Jan at 01:00"]' ]
}

@test "a meter is high from 80%, and full from 95%" {
	full="${sample/7d 5000 81/7d 5000 95}"

	[ "$(meters level)" = '["normal","normal","normal","high"]' ]
	[ "$(meters level 6000 "$full")" = '["normal","normal","normal","full"]' ]
}

# A Mac that uses most of its memory can still be fine.
@test "memory is high or full by its pressure, not by how much is used" {
	most_used="${sample/500000./1200000.}"
	warning="${sample/51539607552 1/51539607552 2}"
	critical="${sample/51539607552 1/51539607552 4}"

	[ "$(evaluate "stats.meters('$most_used', 6000)[1].percent")" = 82 ]
	[ "$(evaluate "stats.meters('$most_used', 6000)[1].level")" = '"normal"' ]
	[ "$(evaluate "stats.meters('$warning', 6000)[1].level")" = '"high"' ]
	[ "$(evaluate "stats.meters('$critical', 6000)[1].level")" = '"full"' ]
	[[ "$(meters hint 6000 "$critical")" == *'48 GB, critical pressure"'* ]]
}

@test "a limit that has reset since is empty" {
	[ "$(meters percent 9500)" = '[38,60,0,81]' ]
	[[ "$(meters hint 9500)" == *'"Claude, 5 hours: reset at 02:30"'* ]]
}

@test "a limit is old when no session reported it for an hour" {
	[ "$(meters old 8600)" = '[false,false,false,false]' ]
	[ "$(meters old 8601)" = '[false,false,true,true]' ]
}

@test "without Claude's limits, only the machine is shown" {
	[ "$(meters name 6000 "${sample%%@limit*}")" = '["cpu","memory"]' ]
}

# The app's sampling can be cut off, or a session can be writing the limits.
@test "what can't be read is left out" {
	[ "$(meters name 6000 '@cpu\n@memory \n@limit 5h 5000 \n')" = '[]' ]
	[ "$(meters name 6000 '')" = '[]' ]
}

@test "the sample of this Mac can be read" {
	mkdir -p "$BATS_TEST_TMPDIR/claude-limits"
	echo "32 9000" >"$BATS_TEST_TMPDIR/claude-limits/5h"
	node --input-type=module -e "
		import { SAMPLE } from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/stats/stats.js'
		process.stdout.write(SAMPLE)" >"$BATS_TEST_TMPDIR/sample.sh"

	XDG_STATE_HOME="$BATS_TEST_TMPDIR" sh "$BATS_TEST_TMPDIR/sample.sh" >"$BATS_TEST_TMPDIR/sample"

	run node --input-type=module -e "
		import { readFileSync } from 'node:fs'
		import { meters } from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/stats/stats.js'
		for (const { name, percent } of meters(readFileSync('$BATS_TEST_TMPDIR/sample', 'utf8'), 6000)) console.log(name, percent >= 0 && percent <= 100)"
	[ "$output" = $'cpu true\nmemory true\n5h true' ]
}
