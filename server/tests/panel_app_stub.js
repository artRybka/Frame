// app.js on a made-up panel, for tests/test_panel_app_js.py: argv[2] is
// app.js, argv[3] the server's answers to /panel/next, one after another (the
// last one stays; their *_ms count from the start). Prints what the panel was
// told until it is asked to sleep: [[ms since the start, what, details], ...].
const fs = require("fs");

const start = 1798488000000;
let now = start;
const log = [];
const queue = [];
const store = {};
const alarms = {};
let nextId = 1;
const note = (what, details) => log.push([now - start, what, details]);

class Clock extends Date {
  constructor(...a) { a.length ? super(...a) : super(now); }
  static now() { return now; }
}
const ms = (t) => new Date(t.year, t.month - 1, t.day, t.hour, t.minute, t.second).getTime() - start;

const answers = JSON.parse(process.argv[3]).map((a) => {
  for (const k of ["wake_ms", "park_ms"]) if (a[k]) a[k] += start;
  a.wakes_ms = (a.wakes_ms || []).map((t) => t + start);
  return a;
});

const element = { textContent: "", style: {}, addEventListener() {} };
const panel = {
  Date: Clock,
  localStorage: { getItem: (k) => store[k] ?? null, setItem: (k, v) => { store[k] = v; } },
  document: { getElementById: () => element, addEventListener() {}, visibilityState: "visible", body: element },
  performance: { now: () => 1 },
  location: { reload() {} },
  setTimeout: (f, wait) => { queue.push([now + wait, f]); return queue.length; },
  clearTimeout() {},
  setInterval() {},
  addEventListener() {},
  XMLHttpRequest: class {
    open(method, url) { this.url = url; }
    setRequestHeader() {}
    send(body) {
      queue.push([now + 1, () => {
        if (this.url.includes("/panel/next")) {
          this.status = 200;
          this.responseText = JSON.stringify(answers.length > 1 ? answers.shift() : answers[0]);
          this.onload();
        } else {
          const report = JSON.parse(body);
          note("report", report);
        }
        if (this.onloadend) this.onloadend();
      }]);
    }
  },
  webapis: {
    epaper: {
      setScheduleWakeupTime: (t) => { alarms[nextId] = t; note("alarm", ms(t)); return nextId++; },
      getScheduleWakeupTime: (id) => {
        if (!alarms[id] || ms(alarms[id]) + start <= now) throw new Error("UnknownError");
        return alarms[id];
      },
      goToSleep: () => note("sleep"),
      getNetworkStandby: () => "ON",
      setNetworkStandby() {},
      getAutoSleepTime: () => 20,
      setAutoSleepTime() {},
      getScreenRefreshTime: () => ({ hour: "3", minute: "0" }),
      setScreenRefreshTime() {},
      isScheduledPlayBootReason: () => 1,
    },
  },
  FRAME_SERVER: "http://server",
  FRAME_BUILD: "2.0.12",
  innerWidth: 2560,
  innerHeight: 1440,
};
panel.window = panel;

const source = fs.readFileSync(process.argv[2], "utf8");
new Function(...Object.keys(panel), source)(...Object.values(panel));
for (let n = 0; n < 2000 && queue.length && !log.some((l) => l[1] === "sleep"); n++) {
  queue.sort((a, b) => a[0] - b[0]);
  const [at, run] = queue.shift();
  now = Math.max(now, at);
  run();
}
console.log(JSON.stringify(log));
