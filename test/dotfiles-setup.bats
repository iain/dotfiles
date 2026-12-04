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

@test "moves an existing Ed25519 signing key over to the RSA key" {
	echo 'ssh-rsa AAAArsa iain@m3' >"$HOME/.ssh/id_rsa.pub"
	git config --global --unset user.signingKey
	git config --global include.path config.local
	printf '[user]\n  signingKey = ~/.ssh/id_ed25519.pub\n' >"$HOME/.config/git/config.local"

	run -0 "$REPO/bin/dotfiles-setup" identity </dev/null

	[ "$(git config --get user.signingKey)" = "~/.ssh/id_rsa.pub" ]
	[ "$(tail -2 "$REPO/config/git/allowed_signers")" = "# m3
iain@iain.nl ssh-rsa AAAArsa" ]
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

@test "claude sets the tracked settings in each profile, keeping what Claude wrote there" {
	stub_upgrade_tools
	echo '{"model": "opus", "env": {"SHARED": "1"}}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude"
	echo '{"model": "sonnet", "theme": "dark", "env": {"LOCAL": "1"}}' >"$HOME/.claude/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" claude

	[ "$(json_key "$HOME/.claude/settings.json" model)" = '"opus"' ]
	[ "$(json_key "$HOME/.claude/settings.json" theme)" = '"dark"' ]
	[ "$(json_key "$HOME/.claude/settings.json" env)" = '{"LOCAL":"1","SHARED":"1"}' ]
	[ "$(json_key "$HOME/.claude-private/settings.json" model)" = '"opus"' ]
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

# Like the real herdr, adds its hook to the default profile with an absolute
# path unless that exact hook is already there.
stub_herdr_integration() {
	cat >"$BATS_TEST_TMPDIR/stubs/herdr" <<'STUB'
#!/bin/sh
settings=$HOME/.claude/settings.json
hook="bash '$HOME/.claude/hooks/herdr-agent-state.sh' session"
if [ "$1" = integration ] && ! grep -qF "$hook" "$settings"; then
	updated=$(sed "s|\"hooks\": \[|\"hooks\": [\"$hook\", |" "$settings")
	echo "$updated" >"$settings"
fi
STUB
	chmod +x "$BATS_TEST_TMPDIR/stubs/herdr"
}

@test "claude leaves the tracked settings alone while herdr installs its hook" {
	stub_upgrade_tools
	stub_herdr_integration
	echo '{"hooks": ["bash ~/.claude/hooks/other.sh"]}' >"$REPO/claude/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" claude

	[ "$(cat "$REPO/claude/settings.json")" = '{"hooks": ["bash ~/.claude/hooks/other.sh"]}' ]
	grep -qF "\"bash '$HOME/.claude/hooks/herdr-agent-state.sh' session\"" "$HOME/.claude/settings.json"
}

@test "claude gives herdr's tracked hook the form herdr recognises, so it isn't added twice" {
	stub_upgrade_tools
	stub_herdr_integration
	echo '{"hooks": ["bash ~/.claude/hooks/herdr-agent-state.sh session"]}' >"$REPO/claude/settings.json"

	run -0 "$REPO/bin/dotfiles-setup" claude

	[ "$(json_key "$HOME/.claude/settings.json" hooks)" = "[\"bash '$HOME/.claude/hooks/herdr-agent-state.sh' session\"]" ]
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

@test "check-claude fails and names a plugin a profile is missing" {
	stub_upgrade_tools
	printf '#!/bin/sh\n[ -z "$CLAUDE_CONFIG_DIR" ] && echo "  ❯ one@market"\ntrue\n' >"$BATS_TEST_TMPDIR/stubs/claude"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"one@market is not installed in $HOME/.claude-private"* ]]
	[[ "$output" != *"one@market is not installed in $HOME/.claude "* ]]
}

@test "check-claude passes when scripts and plugins are in place" {
	stub_upgrade_tools
	printf '#!/bin/sh\necho "  ❯ one@market"\n' >"$BATS_TEST_TMPDIR/stubs/claude"
	mkdir -p "$HOME/.claude/hooks"
	touch "$HOME/.claude/hooks/here.sh"
	echo '{"enabledPlugins": {"one@market": true}, "statusLine": {"command": "bash ~/.claude/hooks/here.sh"}}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude-private"
	cp "$REPO/claude/settings.json" "$HOME/.claude/"
	cp "$REPO/claude/settings.json" "$HOME/.claude-private/"

	run -0 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"claude OK"* ]]
}

@test "check-claude fails and names a tracked setting a profile changed" {
	stub_upgrade_tools
	printf '#!/bin/sh\necho "  ❯ one@market"\n' >"$BATS_TEST_TMPDIR/stubs/claude"
	echo '{"model": "opus", "hooks": ["bash ~/.claude/hooks/herdr-agent-state.sh session"]}' >"$REPO/claude/settings.json"
	mkdir -p "$HOME/.claude" "$HOME/.claude-private"
	echo "{\"model\": \"opus\", \"theme\": \"dark\", \"hooks\": [\"bash '$HOME/.claude/hooks/herdr-agent-state.sh' session\"]}" >"$HOME/.claude/settings.json"
	echo "{\"model\": \"sonnet\", \"hooks\": [\"bash '$HOME/.claude/hooks/herdr-agent-state.sh' session\"]}" >"$HOME/.claude-private/settings.json"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"$HOME/.claude-private/settings.json differs from claude/settings.json in: model"* ]]
	[[ "$output" != *"$HOME/.claude/settings.json differs"* ]]
}

@test "check-claude fails when Claude Code isn't installed" {
	stub_upgrade_tools
	rm "$BATS_TEST_TMPDIR/stubs/claude"

	run -1 "$REPO/bin/dotfiles-setup" check-claude

	[[ "$output" == *"Claude Code is not installed"* ]]
}

@test "upgrade updates the marketplaces and enabled plugins of each Claude profile" {
	stub_upgrade_tools

	run -0 "$REPO/bin/dotfiles-setup" upgrade

	grep -qx 'default claude plugin marketplace update' "$CALLS"
	grep -qx 'default claude plugin update one@market' "$CALLS"
	grep -qx "$HOME/.claude-private claude plugin marketplace update" "$CALLS"
	grep -qx "$HOME/.claude-private claude plugin update one@market" "$CALLS"
	! grep -q 'off@market' "$CALLS"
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
# includes herdr's, which makes herdr in a new Ghostty think it's nested.
@test "sol reopens Sol without the terminal's environment, like the Dock" {
	stub_sol
	printf '#!/bin/sh\necho "open HERDR_ENV=$HERDR_ENV" >>"%s"\n' "$CALLS" >"$BATS_TEST_TMPDIR/stubs/open"
	export HERDR_ENV=1
	echo '{}' >"$HOME/.config/sol/config.json"

	run -0 "$REPO/bin/dotfiles-setup" sol

	[ "$(cat "$CALLS")" = "open HERDR_ENV=" ]
}
