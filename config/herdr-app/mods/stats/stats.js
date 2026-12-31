// What the stats row knows about this Mac and Claude's usage limits, without
// anything from herdr, so it can be tested outside the app.

const OLD_AFTER = 3600;
const GB = 2 ** 30;
// By kern.memorystatus_vm_pressure_level.
const PRESSURE = {
  1: { level: "normal", title: "normal" },
  2: { level: "high", title: "high" },
  4: { level: "full", title: "critical" },
};
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

// For `sh -c`. iostat's first row is the average since the start, and its last one
// that of the second it waits. claude/statusline.sh writes the limits.
export const SAMPLE = `
echo "@cpu"
/usr/sbin/iostat -n 0 -c 2 -w 1
echo "@memory" $(/usr/sbin/sysctl -n hw.memsize kern.memorystatus_vm_pressure_level)
/usr/bin/vm_stat
for window in 5h 7d; do
  file="\${XDG_STATE_HOME:-$HOME/.local/state}/claude-limits/$window"
  if [ -f "$file" ]; then
    echo "@limit $window $(/usr/bin/stat -f %m "$file") $(cat "$file")"
  fi
done
`;

function levelOf(percent) {
  if (percent >= 95) {
    return "full";
  } else if (percent >= 80) {
    return "high";
  } else {
    return "normal";
  }
}

function meter(name, percent, hint, { level = levelOf(percent), old = false } = {}) {
  return { name, percent, level, hint, old };
}

function cpuMeter(sample) {
  const row = sample.match(/^@cpu\n(?:.*\n){3} *\d+ +\d+ +(\d+) /m);
  if (!row) return null;

  const percent = 100 - Number(row[1]);
  return meter("cpu", percent, `CPU: ${percent}%`);
}

// Like Activity Monitor's "Memory Used": that of apps, wired and compressed. macOS
// fills and compresses memory long before it runs short, so its level is that of the
// memory pressure.
function memoryMeter(sample) {
  const [total, pressure] = (sample.match(/^@memory (\d+) (\d+)$/m) ?? []).slice(1).map(Number);
  const pageSize = Number(sample.match(/page size of (\d+) bytes/)?.[1]);
  const pages = (label) => Number(sample.match(new RegExp(`^${label}: +(\\d+)`, "m"))?.[1]);
  const used = pageSize * (pages("Anonymous pages") - pages("Pages purgeable") + pages("Pages wired down") + pages("Pages occupied by compressor"));
  const percent = Math.round((used / total) * 100);
  if (!Number.isFinite(percent)) return null;

  const { level, title } = PRESSURE[pressure] ?? PRESSURE[1];
  return meter("memory", percent, `Memory: ${percent}%, ${Math.round(used / GB)} of ${Math.round(total / GB)} GB, ${title} pressure`, { level });
}

function timeOf(seconds, now) {
  const date = new Date(seconds * 1000);
  const time = [date.getHours(), date.getMinutes()].map((part) => String(part).padStart(2, "0")).join(":");
  if (date.toDateString() === new Date(now * 1000).toDateString()) {
    return `at ${time}`;
  } else {
    return `on ${DAYS[date.getDay()]} ${date.getDate()} ${MONTHS[date.getMonth()]} at ${time}`;
  }
}

function limitMeter(sample, name, title, now) {
  const line = sample.match(new RegExp(`^@limit ${name} (\\d+) (\\d+) (\\d+)$`, "m"));
  if (!line) return null;

  const [savedAt, percent, resetsAt] = line.slice(1).map(Number);
  const isOld = now - savedAt > OLD_AFTER;
  if (resetsAt > now) {
    return meter(name, percent, `${title}: ${percent}%, resets ${timeOf(resetsAt, now)}`, { old: isOld });
  } else {
    return meter(name, 0, `${title}: reset ${timeOf(resetsAt, now)}`, { old: isOld });
  }
}

// From what SAMPLE prints. now is in seconds. What can't be read is left out.
export function meters(sample, now) {
  return [
    cpuMeter(sample),
    memoryMeter(sample),
    limitMeter(sample, "5h", "Claude, 5 hours", now),
    limitMeter(sample, "7d", "Claude, 7 days", now),
  ].filter(Boolean);
}
