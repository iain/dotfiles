# Each test gets its own HOME holding an "origin" bare repo and a clone of it
# at ~/Code/app, so worktrees land in ~/Code/worktrees/app like on a real
# machine. The user's git config stays out: it signs commits.

setup_repos() {
	# Physical, as git reports worktree paths with /var resolved to /private/var.
	mkdir -p "$BATS_TEST_TMPDIR/home/Code"
	HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
	export HOME
	# Outside herdr, and with no herdr running, unless a test stubs it: the
	# real one would open real spaces.
	unset HC_TERMINAL_ID
	mkdir -p "$BATS_TEST_TMPDIR/stubs"
	printf '#!/bin/sh\necho "herdr is not running" >&2\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/hc"
	cp "$BATS_TEST_TMPDIR/stubs/hc" "$BATS_TEST_TMPDIR/stubs/herdr-app"
	chmod +x "$BATS_TEST_TMPDIR/stubs/hc" "$BATS_TEST_TMPDIR/stubs/herdr-app"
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

# Makes herdr's core look like it's running, with one terminal in it.
# Usage: herdr_terminal <address> <agent's status> <agent's directory>
# The shell the agent was started from is in the home directory.
herdr_terminal() {
	export XDG_STATE_HOME=$HOME/.local/state
	mkdir -p "$XDG_STATE_HOME/herdr-core/default"
	touch "$XDG_STATE_HOME/herdr-core/default/default.sock"
	jq -n --arg address "$1" --arg status "$2" --arg home "$HOME" \
		'{terminals: [{address: $address, status: $status, cwd: $home}, {address: "t99", cwd: $home}]}' \
		>"$BATS_TEST_TMPDIR/hc-ls"
	jq -n --arg cwd "$3" --arg home "$HOME" '{cwd: $home, foreground: {cwd: $cwd}}' \
		>"$BATS_TEST_TMPDIR/hc-get"
	cat >"$BATS_TEST_TMPDIR/stubs/hc" <<STUB
#!/bin/sh
cat "$BATS_TEST_TMPDIR/hc-\$1"
STUB
}

# Runs the test as if in a terminal of the herdr app, with a fake herdr-app
# that logs each call to $HERDR_LOG.
stub_herdr_app() {
	export HC_TERMINAL_ID=t1
	export HERDR_LOG=$BATS_TEST_TMPDIR/herdr.log
	touch "$HERDR_LOG"
	cat >"$BATS_TEST_TMPDIR/stubs/herdr-app" <<'STUB'
#!/bin/sh
echo "$*" >>"$HERDR_LOG"
STUB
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
