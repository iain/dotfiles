# The logic of the herdr app's dialog that disconnects machines. Its view needs
# the app itself: `herdr-app check ~/.config/herdr-app/mods/remotes`.

# Runs JavaScript that can use the mod's functions, with a stub for hc that
# prints its arguments.
evaluate() {
	node --input-type=module -e "
		import * as remotes from '$BATS_TEST_DIRNAME/../config/herdr-app/mods/remotes/remotes.js'
		let saved = []
		const io = { load: () => saved, save: (list) => { saved = list }, hc: async (...args) => console.log(args.join(' ')) }
		const m1 = { name: 'm1', target: 'me@m1', session: null, state: 'connected' }
		$1"
}

@test "connected and disconnected machines are listed together, by name" {
	run evaluate "console.log(remotes.list([m1], [{ name: 'box', target: 'box' }]).map((r) => r.name + ' ' + r.state).join(', '))"

	[ "$output" = "box disconnected, m1 connected" ]
}

@test "a machine that was added again by hand is listed once" {
	run evaluate "console.log(remotes.list([m1], [{ name: 'm1', target: 'old' }]).map((r) => r.name + ' ' + r.state).join(', '))"

	[ "$output" = "m1 connected" ]
}

@test "an agent's temporary machine isn't listed" {
	run evaluate "console.log(remotes.list([{ ...m1, temporary: true }], []).length)"

	[ "$output" = 0 ]
}

@test "disconnecting removes a machine and remembers it" {
	run evaluate "await remotes.toggle(m1, io); console.log(JSON.stringify(saved))"

	[ "${lines[0]}" = "machine rm m1" ]
	[ "${lines[1]}" = '[{"name":"m1","target":"me@m1","session":null}]' ]
}

@test "connecting adds a machine the way it was" {
	run evaluate "saved = [{ name: 'm1', target: 'me@m1', session: 'work' }, { name: 'box', target: 'box' }]
		await remotes.toggle(remotes.list([], saved)[1], io); console.log(saved.map((r) => r.name).join())"

	[ "${lines[0]}" = "machine add me@m1 --name m1 --session work" ]
	[ "${lines[1]}" = box ]
}

@test "a machine that can't be reached is still remembered" {
	run evaluate "saved = [{ name: 'm1', target: 'me@m1' }]
		const hc = async () => { throw new Error('cannot reach m1') }
		await remotes.toggle(remotes.list([], saved)[0], { ...io, hc }).catch((error) => console.log(error.message)); console.log(saved.length)"

	[ "${lines[0]}" = "cannot reach m1" ]
	[ "${lines[1]}" = 1 ]
}

# hc doesn't tell which command reaches it, so it couldn't be added again.
@test "a machine reached with a command isn't disconnected" {
	run evaluate "await remotes.toggle({ ...m1, via: true }, io).catch((error) => console.log(error.message)); console.log(saved.length)"

	[[ "${lines[0]}" == "m1 is reached with a command"* ]]
	[ "${lines[1]}" = 0 ]
}
