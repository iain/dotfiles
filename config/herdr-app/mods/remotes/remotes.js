// What the dialog knows about machines, without anything from herdr, so it can
// be tested outside the app.

const DISCONNECTED = "disconnected";

// `machines` is what `hc machine ls` prints, `saved` the ones disconnected here.
export function list(machines, saved) {
  const known = machines.filter((machine) => !machine.temporary);
  const disconnected = saved
    .filter(({ name }) => !machines.some((machine) => machine.name === name))
    .map((machine) => ({ ...machine, state: DISCONNECTED }));
  return [...known, ...disconnected].sort((a, b) => a.name.localeCompare(b.name));
}

export function isDisconnected(remote) {
  return remote.state === DISCONNECTED;
}

// `io` runs hc, and loads and saves the disconnected machines.
export async function toggle(remote, io) {
  if (isDisconnected(remote)) {
    await connect(remote, io);
  } else {
    await disconnect(remote, io);
  }
}

async function connect({ name, target, session }, { hc, load, save }) {
  const sessionArgs = session ? ["--session", session] : [];
  await hc("machine", "add", target, "--name", name, ...sessionArgs);
  save(load().filter((machine) => machine.name !== name));
}

// Remembers it first: when closing the dialog stops this halfway, it's still listed.
async function disconnect({ name, target, session, via }, { hc, load, save }) {
  if (via) throw new Error(`${name} is reached with a command, which hc can't tell, so it couldn't be added again.`);
  save([...load().filter((machine) => machine.name !== name), { name, target, session }]);
  await hc("machine", "rm", name);
}
