// People analysing at the same time: each waits for the server's 10 s analysis of a new position, then moves on.
import http from "k6/http";
import { Counter, Trend } from "k6/metrics";

const TARGET = "http://127.0.0.1:4999";
const USERS = Number(__ENV.USERS);
const OFFSET = Number(__ENV.OFFSET || 0);
const MOVETIME = 10000;
const tokens = JSON.parse(open("/opt/loadtest-chess/out/tokens.json"));
const fens = JSON.parse(open("/opt/loadtest-chess/out/analysis-fens.json"));

const total = new Trend("analysis_total", true);
const done = new Counter("analysis_done");
const gaveUp = new Counter("analysis_gave_up");
const broken = new Counter("analysis_broken");

export const options = {
  scenarios: { people: { executor: "constant-vus", vus: USERS, duration: "120s", gracefulStop: "100s" } },
  summaryTrendStats: ["med", "p(95)", "max"],
};

const uuid = () => "xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx".replace(/x/g, () => Math.floor(Math.random() * 16).toString(16));
let session;
const QUERY = `subscription Analysis($input: AnalysisInput!) {
  analysis(input: $input) { requestId seq source final depth error { code retryAfterMs } }
}`;

export default function () {
  session = session || uuid();
  const fen = fens[(OFFSET + (__VU - 1) + __ITER * USERS) % fens.length];
  const res = http.post(
    `${TARGET}/graphql`,
    JSON.stringify({ query: QUERY, variables: { input: { requestId: uuid(), sessionId: session, fen, lines: 3, movetimeMs: MOVETIME } } }),
    { headers: { "content-type": "application/json", accept: "text/event-stream", authorization: `Bearer ${tokens[(__VU - 1) % tokens.length]}` }, timeout: "120s" },
  );
  const events = String(res.body || "")
    .split("\n")
    .filter((l) => l.startsWith("data:") && l.length > 6)
    .map((l) => { try { return JSON.parse(l.slice(5)); } catch { return null; } })
    .filter(Boolean);
  const analysis = events.map((e) => e.data && e.data.analysis).filter(Boolean);
  const error = analysis.find((a) => a.error);
  if (res.status === 200 && analysis.some((a) => a.final && !a.error)) {
    done.add(1);
    total.add(res.timings.duration);
  } else if (error) {
    gaveUp.add(1, { code: error.error.code });
    if (__ENV.DEBUG) console.log(error.error.code);
  } else {
    broken.add(1);
    if (__VU === 1) console.log("unexpected", res.status, String(res.body).slice(0, 400));
  }
}

export function handleSummary(d) {
  const m = d.metrics;
  const t = m.analysis_total ? m.analysis_total.values : {};
  const n = (k) => (m[k] ? m[k].values.count : 0);
  const r = {
    step: "analysis", people: USERS, done: n("analysis_done"), gaveUp: n("analysis_gave_up"), broken: n("analysis_broken"),
    medianS: t.med ? +(t.med / 1000).toFixed(1) : null, p95S: t["p(95)"] ? +(t["p(95)"] / 1000).toFixed(1) : null,
  };
  return { stdout: "RESULT " + JSON.stringify(r) + "\n" };
}
