#!/usr/bin/env bats

load test_helper

setup() {
	stub_rex
	unset SSH_CONNECTION SUDO_USER
	PATH=$BATS_TEST_DIRNAME/../bin:$PATH
}

teardown() {
	if [ -n "${viewer_pid:-}" ]; then
		kill "$viewer_pid" 2>/dev/null || true
	fi
}

# A process titled the way sshd titles a login's session, which is what the
# Rex app on another machine shows up as when it reaches this server over SSH.
start_ssh_viewer() {
	(exec -a "sshd-session: $USER" sleep 30) &
	viewer_pid=$!
	until ps -o command= -p "$viewer_pid" | grep -q '^sshd-session'; do :; done
}

# Answers `rex client ls` with one Rex app per "transport pid" argument.
clients() {
	local apps=() transport pid
	for client in "$@"; do
		read -r transport pid <<<"$client"
		apps+=("{\"info\": {\"kind\": \"app\"}, \"principal\": {\"transport\": \"$transport\", \"pid\": $pid}}")
	done
	local IFS=,
	echo "{\"clients\": [${apps[*]}]}" >"$REX_REPLIES/client ls"
}

@test "an app attached over ssh to this pane's session is a remote viewer" {
	start_ssh_viewer
	clients "unix $$" "unix $viewer_pid"

	run rex-remote-viewer
	[ "$status" -eq 0 ]
	grep -q -- "client ls -s block:caller --json --autostart=false" "$REX_LOG"
}

@test "an app attached over the network is a remote viewer" {
	clients "unix $$" "tailscale 0"

	run rex-remote-viewer
	[ "$status" -eq 0 ]
}

@test "no viewer when the apps are local and only a command came over ssh" {
	start_ssh_viewer
	cat >"$REX_REPLIES/client ls" <<-JSON
		{"clients": [
		  {"info": {"kind": "app"}, "principal": {"transport": "unix", "pid": $$}},
		  {"info": {"kind": "cli"}, "principal": {"transport": "unix", "pid": $viewer_pid}}
		]}
	JSON

	run rex-remote-viewer
	[ "$status" -eq 1 ]
}

@test "no viewer when Rex doesn't answer" {
	printf '#!/bin/sh\necho "Error: no Rex server is running" >&2\nexit 1\n' >"$BATS_TEST_TMPDIR/stubs/rex"

	run rex-remote-viewer
	[ "$status" -eq 1 ]
}
