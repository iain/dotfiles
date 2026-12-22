load test_helper

setup() {
	setup_repos
	export XDG_STATE_HOME=$HOME/state
	NEW=$XDG_STATE_HOME/follow-ups/app.md
	OLD=$XDG_STATE_HOME/pr-ready/app.md
	PATH=$BATS_TEST_DIRNAME/../claude/skills/follow-ups:$PATH
}

@test "follow-ups-list creates one list per repo, shared by its worktrees" {
	git -C "$REPO" worktree add --quiet -b other "$HOME/elsewhere"
	cd "$HOME/elsewhere"

	run follow-ups-list

	[ "$status" -eq 0 ]
	[ "$output" = "$NEW" ]
	[ -f "$NEW" ]
}

# Sessions started before the move still write to the old path.
@test "follow-ups-list moves a list from /pr-ready's old path, which keeps working" {
	mkdir -p "$(dirname "$OLD")"
	echo "old entry" >"$OLD"
	cd "$REPO"

	run follow-ups-list

	[ "$status" -eq 0 ]
	[ "$output" = "$NEW" ]
	[ "$(cat "$NEW")" = "old entry" ]
	echo "from an old session" >>"$OLD"
	grep -qxF "from an old session" "$NEW"
}

@test "follow-ups-list keeps the entries of both lists, once, when there are two" {
	mkdir -p "$(dirname "$OLD")" "$(dirname "$NEW")"
	echo "old entry" >"$OLD"
	echo "new entry" >"$NEW"
	cd "$REPO"

	follow-ups-list
	follow-ups-list

	[ "$(cat "$NEW")" = "new entry
old entry" ]
}
