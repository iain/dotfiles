# Each test gets its own HOME holding an "origin" bare repo and a clone of it
# at ~/Code/app, so worktrees land in ~/Code/worktrees/app like on a real
# machine. The user's git config stays out: it signs commits.

setup_repos() {
	# Physical, as git reports worktree paths with /var resolved to /private/var.
	mkdir -p "$BATS_TEST_TMPDIR/home/Code"
	HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
	export HOME
	# Outside Rex, and with no Rex running, unless a test stubs it: the real
	# one answers from any terminal, and its hooks would open real tabs.
	# Nor run by Claude, which gets no tabs, even when it runs these tests.
	unset REX_BLOCK REX_WORKTREE_FOCUS CLAUDECODE
	mkdir -p "$BATS_TEST_TMPDIR/stubs"
	printf '#!/bin/sh\necho "Error: no Rex server is running" >&2\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/rex"
	chmod +x "$BATS_TEST_TMPDIR/stubs/rex"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH

	# worktrunk with this repo's config, which mise's XDG_CONFIG_HOME would
	# otherwise take from the real home.
	export XDG_CONFIG_HOME=$HOME/.config
	mkdir -p "$XDG_CONFIG_HOME/worktrunk"
	cp "$BATS_TEST_DIRNAME/../config/worktrunk/config.toml" "$XDG_CONFIG_HOME/worktrunk/"

	export GIT_CONFIG_NOSYSTEM=1
	export GIT_CONFIG_GLOBAL=$HOME/.gitconfig
	git config --global user.name Test
	git config --global user.email test@example.com
	git config --global init.defaultBranch main
	git config --global advice.detachedHead false

	ORIGIN=$BATS_TEST_TMPDIR/origin.git
	REPO=$HOME/Code/app
	git init --quiet --bare "$ORIGIN"
	git clone --quiet "$ORIGIN" "$REPO" 2>/dev/null
	git -C "$REPO" commit --quiet --allow-empty -m "first"
	git -C "$REPO" push --quiet origin main
	git -C "$REPO" remote set-head origin main

	PATH=$BATS_TEST_DIRNAME/../bin:$PATH
}

# Pushes a commit to refs/pull/<n>/head on origin, the way GitHub publishes a
# pull request's head, and prints that commit.
open_pull_request() {
	local number=$1 scratch=$BATS_TEST_TMPDIR/pr-$1
	git clone --quiet "$ORIGIN" "$scratch" 2>/dev/null
	git -C "$scratch" commit --quiet --allow-empty -m "pull request $number"
	git -C "$scratch" push --quiet origin "HEAD:refs/pull/$number/head"
	git -C "$scratch" rev-parse HEAD
}

# Puts a fake rex on PATH that logs each call to $REX_LOG. It answers with
# what rex_replies set for the first two words of the call, or else for the
# first word, or else "{}". A call containing $REX_REFUSE fails the way the
# app does with Remote Control off. REX_BLOCK names the pane the scripts run in.
stub_rex() {
	export REX_BLOCK=block:caller
	export REX_LOG=$BATS_TEST_TMPDIR/rex.log
	export REX_REPLIES=$BATS_TEST_TMPDIR/rex-replies
	mkdir -p "$BATS_TEST_TMPDIR/stubs" "$REX_REPLIES"
	cat >"$BATS_TEST_TMPDIR/stubs/rex" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$REX_LOG"
if [ -n "${REX_REFUSE:-}" ] && [[ "$*" == *"$REX_REFUSE"* ]]; then
	echo "Error: Rex.app is not accepting actions." >&2
	exit 1
elif [ -f "$REX_REPLIES/$1 $2" ]; then
	cat "$REX_REPLIES/$1 $2"
elif [ -f "$REX_REPLIES/$1" ]; then
	cat "$REX_REPLIES/$1"
else
	echo '{}'
fi
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/rex"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH
}

# Fails when the fake rex was called with a line matching the pattern. A bare
# `! grep` can't fail a bats test anywhere but on its last line.
not_logged() {
	if [ -f "$REX_LOG" ] && grep -q -- "$1" "$REX_LOG"; then
		echo "rex was called with: $(grep -- "$1" "$REX_LOG")"
		return 1
	fi
}

# Waits up to five seconds for the fake rex to be called with exactly this
# line, for worktrunk's post-* hooks, which run in the background.
eventually_logged() {
	local tries=0
	while ! { [ -f "$REX_LOG" ] && grep -qxF -- "$1" "$REX_LOG"; }; do
		tries=$((tries + 1))
		if [ "$tries" -gt 50 ]; then
			echo "rex was never called with: $1"
			return 1
		fi
		sleep 0.1
	done
}

# Waits up to five seconds for worktrunk's background post-switch hook on the
# path to finish: it has listed tabs (after pre-start did once) and no
# rex-worktree for the path runs any more.
wait_for_post_switch() {
	local path=$1 tries=0 listed
	while true; do
		listed=$(grep -c '^window ls' "$REX_LOG" 2>/dev/null || true)
		if [ "${listed:-0}" -ge 2 ] && ! pgrep -f "rex-worktree open.*$path" >/dev/null; then
			return 0
		fi
		tries=$((tries + 1))
		if [ "$tries" -gt 50 ]; then
			echo "worktrunk's post-switch hook on $path never finished"
			return 1
		fi
		sleep 0.1
	done
}

# Usage: rex_replies "client ls" <<<'{"clients": ...}'
rex_replies() {
	cat >"$REX_REPLIES/$1"
}

# Makes the fake rex list sessions with these labels, as session:<label>.
rex_sessions() {
	local label sessions='[]'
	for label in "$@"; do
		sessions=$(jq -c --arg label "$label" '. + [{session_id: ("session:" + $label), label: $label}]' <<<"$sessions")
	done
	jq -n --argjson sessions "$sessions" '{sessions: $sessions}' | rex_replies ls
}

# Makes the fake rex list windows (tabs) with these labels, as window:<label>,
# each with the focused block block:<label>, whichever session is asked for.
rex_windows() {
	local label windows='[]'
	for label in "$@"; do
		windows=$(jq -c --arg label "$label" '. + [{window_id: ("window:" + $label), label: $label, focused_block_id: ("block:" + $label)}]' <<<"$windows")
	done
	jq -n --argjson windows "$windows" '{windows: $windows}' | rex_replies "window ls"
}

# Puts a fake gh on PATH. `gh pr view <n>` answers with the state set by
# pull_request_state. `gh pr list` answers from the pull requests that
# merged_pull_request added, filtered by --author @me and --head, and formatted
# by the caller's --jq. Every other call prints nothing.
stub_gh() {
	mkdir -p "$BATS_TEST_TMPDIR/stubs" "$BATS_TEST_TMPDIR/pr-states"
	echo '[]' >"$BATS_TEST_TMPDIR/merged-prs.json"
	cat >"$BATS_TEST_TMPDIR/stubs/gh" <<STUB
#!/usr/bin/env bash
if [ "\$1 \$2" = "pr view" ]; then
	cat "$BATS_TEST_TMPDIR/pr-states/\$3"
elif [ "\$1 \$2" = "pr list" ]; then
	author="" head="" format=".[]"
	while [ \$# -gt 0 ]; do
		case "\$1" in
			--author) author=\$2; shift ;;
			--head) head=\$2; shift ;;
			--jq) format=\$2; shift ;;
		esac
		shift
	done
	jq --arg author "\$author" --arg head "\$head" \\
		'map(select((\$author != "@me" or .author == "me") and (\$head == "" or .headRefName == \$head)))' \\
		"$BATS_TEST_TMPDIR/merged-prs.json" | jq -r "\$format"
fi
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/gh"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH
}

pull_request_state() {
	echo "$2" >"$BATS_TEST_TMPDIR/pr-states/$1"
}

# Usage: merged_pull_request <number> <branch> <head commit> [author]
# The author defaults to "me", the one `gh pr list --author @me` finds.
merged_pull_request() {
	local file=$BATS_TEST_TMPDIR/merged-prs.json
	jq --argjson number "$1" --arg branch "$2" --arg head "$3" --arg author "${4:-me}" \
		'. + [{number: $number, headRefName: $branch, headRefOid: $head, author: $author}]' \
		"$file" >"$file.new"
	mv "$file.new" "$file"
}

# Adds a commit to refs/pull/<n>/head on origin that the clone doesn't have,
# the way GitHub's "Update branch" button or a bot does, and prints it.
push_to_pull_request() {
	local number=$1 scratch=$BATS_TEST_TMPDIR/push-pr-$1
	git clone --quiet "$ORIGIN" "$scratch" 2>/dev/null
	git -C "$scratch" fetch --quiet origin "refs/pull/$number/head"
	git -C "$scratch" switch --quiet --detach FETCH_HEAD
	git -C "$scratch" commit --quiet --allow-empty -m "pushed from GitHub"
	git -C "$scratch" push --quiet origin "HEAD:refs/pull/$number/head"
	git -C "$scratch" rev-parse HEAD
}

# Pushes the branch from the clone, then deletes it on origin, the way GitHub
# does once a pull request is merged.
push_and_delete_on_origin() {
	git -C "$REPO" push --quiet --set-upstream origin "$1" 2>/dev/null
	git -C "$REPO" push --quiet origin --delete "$1" 2>/dev/null
}

# Pushes a commit to origin's main that the clone hasn't fetched, and prints it.
advance_origin_main() {
	local scratch=$BATS_TEST_TMPDIR/advance
	git clone --quiet "$ORIGIN" "$scratch" 2>/dev/null
	git -C "$scratch" commit --quiet --allow-empty -m "newer on main"
	git -C "$scratch" push --quiet origin main
	git -C "$scratch" rev-parse HEAD
}

# Puts a fake fzf on PATH. It saves the rows it was offered, without colours,
# to $FZF_OFFERED, and chooses the first row containing $FZF_PICK; a script
# that runs fzf more than once gets the next line of FZF_PICK each time. With
# --print-query it first prints $FZF_QUERY, as if that had been typed; leaving
# FZF_PICK empty then means nothing matched. With neither set, it exits the
# way Escape makes it. With neither set it exits like
# Escape does.
stub_fzf() {
	export FZF_OFFERED=$BATS_TEST_TMPDIR/fzf-offered
	mkdir -p "$BATS_TEST_TMPDIR/stubs"
	cat >"$BATS_TEST_TMPDIR/stubs/fzf" <<'STUB'
#!/usr/bin/env bash
sed $'s/\033\\[[0-9;]*m//g' >"$FZF_OFFERED"
if [ -z "${FZF_PICK:-}${FZF_QUERY:-}" ]; then
	exit 130
fi
for argument in "$@"; do
	if [ "$argument" = --print-query ]; then
		printf '%s\n' "${FZF_QUERY:-}"
	fi
done
if [ -n "${FZF_PICK:-}" ]; then
	echo run >>"$FZF_OFFERED.runs"
	pick=$(sed -n "$(wc -l <"$FZF_OFFERED.runs")p" <<<"$FZF_PICK")
	grep -F -m1 -- "$pick" "$FZF_OFFERED"
fi
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/fzf"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH
}

# The visible text of the rows fzf was offered, without the two hidden fields.
offered() {
	cut -f3- "$FZF_OFFERED"
}

# The last line of $output. ${lines[-1]} needs bash 4.3, and CI runs macOS's
# bash 3.2, which install.sh must work with on a new Mac.
last_line() {
	# shellcheck disable=SC2154 # bats sets lines
	printf '%s\n' "${lines[${#lines[@]} - 1]}"
}
