#!/usr/bin/env bats
# dotfiles-setup finds the repo through its own path, so each test runs a copy
# inside a throwaway repo, and the real allowed_signers stays untouched.

setup() {
	bats_require_minimum_version 1.5.0
	export HOME=$BATS_TEST_TMPDIR/home
	REPO=$BATS_TEST_TMPDIR/repo
	mkdir -p "$HOME/.ssh" "$HOME/.config/git" "$REPO/bin" "$REPO/config/git" "$BATS_TEST_TMPDIR/stubs"
	cp "$BATS_TEST_DIRNAME/../bin/dotfiles-setup" "$REPO/bin/"
	printf '# m1\niain@iain.nl ssh-ed25519 AAAAold\n' >"$REPO/config/git/allowed_signers"

	echo 'ssh-ed25519 AAAAnew iain@m3' >"$HOME/.ssh/id_ed25519.pub"
	export GIT_CONFIG_NOSYSTEM=1
	export GIT_CONFIG_GLOBAL=$HOME/.config/git/config
	git config --global user.email iain@iain.nl
	git config --global user.signingKey '~/.ssh/id_ed25519.pub'

	cat >"$BATS_TEST_TMPDIR/stubs/scutil" <<<'#!/bin/sh
echo m3'
	chmod +x "$BATS_TEST_TMPDIR/stubs/scutil"
	PATH=$BATS_TEST_TMPDIR/stubs:$PATH

	# Never the installed app, whose icon the herdr step would change.
	export HERDR_APP=$BATS_TEST_TMPDIR/Herdr.app
}

@test "allows this machine's signing key" {
	run -0 "$REPO/bin/dotfiles-setup" identity </dev/null

	[ "$(tail -2 "$REPO/config/git/allowed_signers")" = "# m3
iain@iain.nl ssh-ed25519 AAAAnew" ]
}

@test "doesn't allow a signing key twice" {
	"$REPO/bin/dotfiles-setup" identity </dev/null

	run -0 "$REPO/bin/dotfiles-setup" identity </dev/null

	[ "$(grep -c AAAAnew "$REPO/config/git/allowed_signers")" -eq 1 ]
}

@test "leaves allowed_signers alone without a signing key" {
	rm "$HOME/.ssh/id_ed25519.pub"

	run -0 "$REPO/bin/dotfiles-setup" identity </dev/null

	[ "$(cat "$REPO/config/git/allowed_signers")" = "# m1
iain@iain.nl ssh-ed25519 AAAAold" ]
}

@test "suggests the name and email of the GitHub account" {
	cat >"$BATS_TEST_TMPDIR/stubs/gh" <<<'#!/bin/sh
[ "$*" = "api user --jq .name" ] && echo "Iain Hecker"
[ "$*" = "api user --jq .email" ] && echo "iain@iain.nl"
true'
	chmod +x "$BATS_TEST_TMPDIR/stubs/gh"

	# script(1) gives the prompts a terminal; Enter takes each default.
	printf '\n\n\n' | script -q /dev/null "$REPO/bin/dotfiles-setup" identity

	grep -qx '  name = Iain Hecker' "$HOME/.config/git/config.local"
	grep -qx '  email = iain@iain.nl' "$HOME/.config/git/config.local"
}

# For `signing`: gh reports being logged out, so GitHub isn't consulted.
stub_logged_out_gh() {
	printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/gh"
	chmod +x "$BATS_TEST_TMPDIR/stubs/gh"
}

@test "signing fails and prints the fix when the key isn't allowed" {
	stub_logged_out_gh
	touch "$HOME/.config/git/config.local"

	run -1 "$REPO/bin/dotfiles-setup" signing

	[[ "$output" == *"iain@iain.nl ssh-ed25519 AAAAnew"* ]]
}

@test "signing passes when the chain is complete" {
	stub_logged_out_gh
	touch "$HOME/.config/git/config.local"
	echo 'iain@iain.nl ssh-ed25519 AAAAnew' >>"$REPO/config/git/allowed_signers"

	run -0 "$REPO/bin/dotfiles-setup" signing

	[[ "$output" == *"signing OK"* ]]
}

# For `upgrade`: claude, vim, brew and softwareupdate become stubs that log
# their calls to $CALLS, and nothing else but ruby and the system's own
# programs is on PATH, so no real update ever runs.
stub_upgrade_tools() {
	# The stubs log the Claude profile; the one running the tests isn't theirs.
	unset CLAUDE_CONFIG_DIR
	export CALLS=$BATS_TEST_TMPDIR/calls
	touch "$CALLS"
	mkdir -p "$REPO/claude"
	echo '{"enabledPlugins": {"one@market": true, "off@market": false}}' >"$REPO/claude/settings.json"
	for tool in claude vim brew softwareupdate; do
		printf '#!/bin/sh\necho "${CLAUDE_CONFIG_DIR:-default} %s $*" >>"$CALLS"\n' "$tool" >"$BATS_TEST_TMPDIR/stubs/$tool"
		chmod +x "$BATS_TEST_TMPDIR/stubs/$tool"
	done
	PATH=$BATS_TEST_TMPDIR/stubs:$(dirname "$(command -v ruby)"):/usr/bin:/bin
}

# Prints one key of a JSON file, as JSON.
json_key() {
	ruby -rjson -e 'puts JSON.generate(JSON.parse(File.read(ARGV[0]))[ARGV[1]])' "$1" "$2"
}

@test "claude sets the tracked settings, keeping what Claude wrote there" {
	stub_upgrade_tools
	echo '{"model": "opus", "env": {"SHARED": "1"}}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude"
	echo '{"model": "sonnet", "theme": "dark", "env": {"LOCAL": "1"}}' >"$HOME/.claude/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" claude

	[ "$(json_key "$HOME/.claude/settings.json" model)" = '"opus"' ]
	[ "$(json_key "$HOME/.claude/settings.json" theme)" = '"dark"' ]
	[ "$(json_key "$HOME/.claude/settings.json" env)" = '{"LOCAL":"1","SHARED":"1"}' ]
}

@test "claude replaces a profile's link to the tracked settings with its own file" {
	stub_upgrade_tools
	echo '{"model": "opus", "autoMode": {"environment": ["work"]}}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude"
	ln -s "$REPO/claude/settings.json" "$HOME/.claude/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" claude

	[ ! -L "$HOME/.claude/settings.json" ]
	[ "$(json_key "$HOME/.claude/settings.json" autoMode)" = '{"environment":["work"]}' ]
}

# Like Anthropic's installer, puts claude in ~/.local/bin, which needn't be on PATH.
stub_claude_installer() {
	rm "$BATS_TEST_TMPDIR/stubs/claude"
	cat >"$BATS_TEST_TMPDIR/stubs/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >>"$CALLS"
echo 'mkdir -p "$HOME/.local/bin"'
echo 'printf "#!/bin/sh\necho \"installed claude \$*\" >>\"$CALLS\"\n" >"$HOME/.local/bin/claude"'
echo 'chmod +x "$HOME/.local/bin/claude"'
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/curl"
}

@test "claude installs Claude Code when it's missing, then sets it up" {
	stub_upgrade_tools
	stub_claude_installer

	run -0 "$REPO/bin/dotfiles-setup" claude

	grep -qx 'curl -fsSL https://claude.ai/install.sh' "$CALLS"
	grep -qx 'installed claude plugin install one@market' "$CALLS"
}

@test "claude leaves an installed Claude Code alone" {
	stub_upgrade_tools
	stub_claude_installer
	printf '#!/bin/sh\n' >"$BATS_TEST_TMPDIR/stubs/claude"
	chmod +x "$BATS_TEST_TMPDIR/stubs/claude"

	run -0 "$REPO/bin/dotfiles-setup" claude

	! grep -q curl "$CALLS"
}

@test "check-claude fails and names a hook script that's missing" {
	stub_upgrade_tools
	echo '{"hooks": {"SessionStart": [{"hooks": [{"type": "command", "command": "bash ~/.claude/hooks/gone.sh session"}]}]}}' >"$REPO/claude/settings.json"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"~/.claude/hooks/gone.sh"* ]]
}

@test "check-claude fails and names a plugin that is missing" {
	stub_upgrade_tools
	printf '#!/bin/sh\ntrue\n' >"$BATS_TEST_TMPDIR/stubs/claude"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"one@market is not installed in $HOME/.claude"* ]]
}

@test "check-claude passes when scripts and plugins are in place" {
	stub_upgrade_tools
	printf '#!/bin/sh\necho "  ❯ one@market"\n' >"$BATS_TEST_TMPDIR/stubs/claude"
	mkdir -p "$HOME/.claude/hooks"
	touch "$HOME/.claude/hooks/here.sh"
	echo '{"enabledPlugins": {"one@market": true}, "statusLine": {"command": "bash ~/.claude/hooks/here.sh"}}' >"$REPO/claude/settings.json"
	cp "$REPO/claude/settings.json" "$HOME/.claude/"

	run -0 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"claude OK"* ]]
}

@test "check-claude fails and names a tracked setting that was changed" {
	stub_upgrade_tools
	printf '#!/bin/sh\necho "  ❯ one@market"\n' >"$BATS_TEST_TMPDIR/stubs/claude"
	echo '{"model": "opus", "hooks": ["bash ~/.claude/hooks/other.sh"]}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude"
	echo '{"model": "sonnet", "theme": "dark", "hooks": ["bash ~/.claude/hooks/other.sh"]}' >"$HOME/.claude/settings.json"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"$HOME/.claude/settings.json differs from claude/settings.json in: model"* ]]
}

@test "check-claude fails when Claude Code isn't installed" {
	stub_upgrade_tools
	rm "$BATS_TEST_TMPDIR/stubs/claude"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"Claude Code is not installed"* ]]
}

@test "upgrade updates the marketplaces and enabled plugins of Claude" {
	stub_upgrade_tools

	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx 'default claude plugin marketplace update' "$CALLS"
	grep -qx 'default claude plugin update one@market' "$CALLS"
	! grep -q 'off@market' "$CALLS"
}

# Claude keeps .claude.json somewhere else when it's set, even to ~/.claude.
@test "runs Claude without a CLAUDE_CONFIG_DIR from the environment" {
	stub_upgrade_tools
	export CLAUDE_CONFIG_DIR=$HOME/elsewhere

	run -0 "$REPO/bin/dotfiles-setup" claude
	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx 'default claude plugin install one@market' "$CALLS"
	grep -qx 'default claude plugin update one@market' "$CALLS"
	! grep -q 'elsewhere claude' "$CALLS"
}

@test "upgrade updates vim-plug and the vim plugins" {
	stub_upgrade_tools

	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx "default vim -N -u $HOME/.vimrc -es +PlugUpgrade +PlugUpdate --sync +qa" "$CALLS"
}

@test "upgrade relinks formulae that a failed upgrade left unlinked" {
	stub_upgrade_tools
	cat >"$BATS_TEST_TMPDIR/stubs/brew" <<'STUB'
#!/bin/sh
echo "brew $*" >>"$CALLS"
if [ "$1" = info ]; then
	echo '{"formulae": [
		{"name": "gh", "keg_only": false, "linked_keg": null},
		{"name": "libpq", "keg_only": true, "linked_keg": null},
		{"name": "git", "keg_only": false, "linked_keg": "2.56.0"}
	]}'
fi
STUB

	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx 'brew link gh' "$CALLS"
	! grep -q 'brew link libpq\|brew link git' "$CALLS"
}

@test "upgrade lists pending macOS updates without installing them" {
	stub_upgrade_tools

	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx 'default softwareupdate --list' "$CALLS"
	! grep -q 'softwareupdate --install' "$CALLS"
}

@test "upgrade --dry-run says what it would change, and changes nothing" {
	stub_upgrade_tools
	cat >"$BATS_TEST_TMPDIR/stubs/brew" <<'STUB'
#!/bin/sh
echo "brew $*" >>"$CALLS"
[ "$1" = info ] && echo '{"formulae": [{"name": "gh", "keg_only": false, "linked_keg": null}]}'
true
STUB

	run -0 "$REPO/bin/dotfiles-setup" upgrade --dry-run

	[[ "$output" == *"would run: claude plugin update one@market"* ]]
	[[ "$output" == *"would run: brew link gh"* ]]
	! grep -q 'claude\|vim\|brew link' "$CALLS"
}

# Sol's process, and the commands that quit and reopen it, log to $CALLS. The
# path is written into each stub, as Sol is reopened without the environment.
stub_sol() {
	export CALLS=$BATS_TEST_TMPDIR/calls
	touch "$CALLS"
	for tool in osascript open; do
		printf '#!/bin/sh\necho "%s $*" >>"%s"\n' "$tool" "$CALLS" >"$BATS_TEST_TMPDIR/stubs/$tool"
		chmod +x "$BATS_TEST_TMPDIR/stubs/$tool"
	done
	printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/pgrep"
	chmod +x "$BATS_TEST_TMPDIR/stubs/pgrep"
	mkdir -p "$HOME/.config/sol"
}

# A shortcuts map replaces Sol's defaults, emoji picker included, as a whole.
@test "sol leaves its default shortcuts alone when the config has none" {
	stub_sol
	echo '{"globalShortcut": "option"}' >"$HOME/.config/sol/config.json"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ "$(ruby -rjson -e 'p JSON.parse(File.read(ARGV[0])).key?("shortcuts")' "$HOME/.config/sol/config.json")" = false ]
}

@test "sol hides Apple Mail and Calendar, keeping the items hidden in Sol" {
	stub_sol
	echo '{"disabledItemIds": ["file:///Applications/Raycast.app/"]}' >"$HOME/.config/sol/config.json"

	run -0 "$REPO/bin/dotfiles-setup" sol

	run -0 ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["disabledItemIds"]' "$HOME/.config/sol/config.json"
	[ "$output" = "file:///Applications/Raycast.app/
file:///System/Applications/Mail.app/
file:///System/Applications/Calendar.app/
file:///Applications/Proton%20Mail%20Uninstaller.app/" ]
}

@test "sol leaves a running Sol alone when its config is already set" {
	stub_sol
	echo '{"shortcuts": {}}' >"$HOME/.config/sol/config.json"
	"$REPO/bin/dotfiles-setup" sol
	: >"$CALLS"
	printf '#!/bin/sh\n[ "$*" = "-x sol" ]\n' >"$BATS_TEST_TMPDIR/stubs/pgrep"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ ! -s "$CALLS" ]
}

# The stubbed Sol takes a moment to exit after being told to quit, like the real one.
@test "sol quits a running Sol before the change and reopens it once it has exited" {
	stub_sol
	export RUNNING=$BATS_TEST_TMPDIR/sol-running
	touch "$RUNNING"
	printf '#!/bin/sh\n[ "$*" = "-x sol" ] && [ -e "$RUNNING" ]\n' >"$BATS_TEST_TMPDIR/stubs/pgrep"
	printf '#!/bin/sh\necho "osascript $*" >>"$CALLS"\n(sleep 0.5; rm "$RUNNING") &\n' >"$BATS_TEST_TMPDIR/stubs/osascript"
	printf '#!/bin/sh\n[ -e "%s" ] && echo "open while running" >>"%s" || echo "open after exit" >>"%s"\n' "$RUNNING" "$CALLS" "$CALLS" >"$BATS_TEST_TMPDIR/stubs/open"
	echo '{}' >"$HOME/.config/sol/config.json"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ "$(cat "$CALLS")" = 'osascript -e quit app "Sol"
open after exit' ]
}

# Sol misses new links in its scripts folder until it restarts.
@test "sol restarts a running Sol that started before a script was added" {
	stub_sol
	echo '{"shortcuts": {}}' >"$HOME/.config/sol/config.json"
	"$REPO/bin/dotfiles-setup" sol
	: >"$CALLS"
	export RUNNING=$BATS_TEST_TMPDIR/sol-running
	touch "$RUNNING"
	printf '#!/bin/sh\n[ "$*" = "-x sol" ] && [ -e "$RUNNING" ] && echo 123\n' >"$BATS_TEST_TMPDIR/stubs/pgrep"
	printf '#!/bin/sh\necho "osascript $*" >>"$CALLS"\nrm "$RUNNING"\n' >"$BATS_TEST_TMPDIR/stubs/osascript"
	printf '#!/bin/sh\n[ "$*" = "-o lstart= -p 123" ] && date -v-1H "+%%a %%b %%e %%T %%Y"\n' >"$BATS_TEST_TMPDIR/stubs/ps"
	chmod +x "$BATS_TEST_TMPDIR/stubs/ps"
	mkdir -p "$HOME/.config/sol/scripts"
	ln -s "$REPO/new.applescript" "$HOME/.config/sol/scripts/new.applescript"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ "$(cat "$CALLS")" = 'osascript -e quit app "Sol"
open -a Sol' ]
}

@test "sol leaves a running Sol alone that started after its scripts were added" {
	stub_sol
	echo '{"shortcuts": {}}' >"$HOME/.config/sol/config.json"
	mkdir -p "$HOME/.config/sol/scripts"
	ln -s "$REPO/old.applescript" "$HOME/.config/sol/scripts/old.applescript"
	"$REPO/bin/dotfiles-setup" sol
	: >"$CALLS"
	printf '#!/bin/sh\n[ "$*" = "-x sol" ] && echo 123\n' >"$BATS_TEST_TMPDIR/stubs/pgrep"
	printf '#!/bin/sh\n[ "$*" = "-o lstart= -p 123" ] && date -v+1H "+%%a %%b %%e %%T %%Y"\n' >"$BATS_TEST_TMPDIR/stubs/ps"
	chmod +x "$BATS_TEST_TMPDIR/stubs/ps"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ ! -s "$CALLS" ]
}

# Apps launched from Sol inherit its environment, and from a terminal that
# includes Rex's, which makes a shell in a new terminal think it's in Rex's pane.
@test "sol reopens Sol without the terminal's environment, like the Dock" {
	stub_sol
	printf '#!/bin/sh\necho "open REX_BLOCK=$REX_BLOCK" >>"%s"\n' "$CALLS" >"$BATS_TEST_TMPDIR/stubs/open"
	export REX_BLOCK=block:terminal
	echo '{}' >"$HOME/.config/sol/config.json"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ "$(cat "$CALLS")" = "open REX_BLOCK=" ]
}

@test "herdr sets the Spectral theme and turns telemetry off, keeping what the app wrote there" {
	mkdir -p "$HOME/.config/herdr-app"
	echo '{"zoom": 1.2, "telemetry": true, "theme": "ink"}' >"$HOME/.config/herdr-app/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ "$(json_key "$HOME/.config/herdr-app/settings.json" theme)" = '{"light":"spectral-light","dark":"spectral-dark"}' ]
	[ "$(json_key "$HOME/.config/herdr-app/settings.json" telemetry)" = false ]
	[ "$(json_key "$HOME/.config/herdr-app/settings.json" zoom)" = 1.2 ]
}

@test "herdr uses Ghostty's font" {
	run -0 "$REPO/bin/dotfiles-setup" herdr

	ghostty=$BATS_TEST_DIRNAME/../config/ghostty/config
	settings=$HOME/.config/herdr-app/settings.json
	[ "$(json_key "$settings" font)" = "\"$(sed -n 's/^font-family = //p' "$ghostty")\"" ]
	[ "$(json_key "$settings" font_size)" = "$(sed -n 's/^font-size = //p' "$ghostty")" ]
}

@test "herdr makes worktrees where the worktree script does" {
	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ "$(json_key "$HOME/.config/herdr-app/settings.json" worktrees)" = '{"directory":"~/Code/worktrees"}' ]
}

@test "herdr opens the worktree dialog with a shortcut, keeping the others" {
	mkdir -p "$HOME/.config/herdr-app"
	echo '{"global": {"cmd-t": "tab.new"}, "terminal": {"cmd-c": "terminal.copy"}}' >"$HOME/.config/herdr-app/keys.json"

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ "$(json_key "$HOME/.config/herdr-app/keys.json" global)" = '{"cmd-t":"tab.new","cmd-shift-g":"mod.open:wt"}' ]
	[ "$(json_key "$HOME/.config/herdr-app/keys.json" terminal)" = '{"cmd-c":"terminal.copy"}' ]
}

# The app only writes its default shortcuts when there's no file yet.
@test "herdr leaves the shortcuts to the app until it has run" {
	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ ! -e "$HOME/.config/herdr-app/keys.json" ]
	[[ "$output" == *"run \`mise run setup-herdr\` again"* ]]
}

@test "herdr writes its settings before the app first runs" {
	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ "$(json_key "$HOME/.config/herdr-app/settings.json" telemetry)" = false ]
}

@test "herdr leaves settings that are already set alone" {
	"$REPO/bin/dotfiles-setup" herdr

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[[ "$output" == *"skip"* ]]
}

# An app without a custom icon, the Spectral icon, and an osascript that logs
# its last two arguments: the icon and the app.
stub_herdr_app() {
	export CALLS=$BATS_TEST_TMPDIR/calls
	touch "$CALLS"
	mkdir -p "$HERDR_APP" "$HOME/Code/spectral/herdr-app"
	touch "$HOME/Code/spectral/herdr-app/icon.svg"
	printf '#!/bin/sh\nshift $(($# - 2))\necho "$*" >>"$CALLS"\necho "${ICON_SET:-true}"\n' >"$BATS_TEST_TMPDIR/stubs/osascript"
	chmod +x "$BATS_TEST_TMPDIR/stubs/osascript"
}

@test "herdr gives the app the Spectral icon" {
	stub_herdr_app

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ "$(cat "$CALLS")" = "$HOME/Code/spectral/herdr-app/icon.svg $HERDR_APP" ]
}

@test "herdr leaves an app that has a custom icon alone" {
	stub_herdr_app
	touch "$HERDR_APP/Icon"$'\r'

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ ! -s "$CALLS" ]
}

@test "herdr replaces a custom icon that's older than the Spectral one" {
	stub_herdr_app
	touch -t 202601010000 "$HERDR_APP/Icon"$'\r'

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ -s "$CALLS" ]
}

@test "herdr doesn't set an icon when the app isn't installed" {
	stub_herdr_app
	rmdir "$HERDR_APP"

	run -0 "$REPO/bin/dotfiles-setup" herdr

	[ ! -s "$CALLS" ]
}

@test "herdr warns when macOS doesn't set the icon" {
	stub_herdr_app

	ICON_SET=false run -0 "$REPO/bin/dotfiles-setup" herdr

	[[ "$output" == *"WARNING: could not set"* ]]
}
