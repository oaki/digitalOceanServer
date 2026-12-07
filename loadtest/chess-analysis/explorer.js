// Browsing the board: one GraphQL `position` per click, at a fixed arrival rate. Throwaway copy on 127.0.0.1 only.
import http from "k6/http";
import { check } from "k6";
import { Rate } from "k6/metrics";

const TARGET = "http://127.0.0.1:4999";
const RATE = Number(__ENV.RATE);
const tokens = JSON.parse(open("/opt/loadtest-chess/out/tokens.json"));
const api = open("/opt/loadtest-chess/app/scripts/load/api.js");
const from = api.indexOf("const FENS = [") + 13;
const FENS = JSON.parse(api.slice(from, api.indexOf("];", from) + 1));

const degraded = new Rate("degraded");

export const options = {
  scenarios: {
    explorer: { executor: "constant-arrival-rate", rate: RATE, timeUnit: "1s", duration: "60s", preAllocatedVUs: 200, maxVUs: 2000, gracefulStop: "15s" },
  },
  summaryTrendStats: ["med", "p(95)", "p(99)", "max"],
};

const QUERY = `query Position($fen: FEN!) {
  position(fen: $fen) { key opening { eco name } book { san share } cachedEval { nodes line { depth score { cp mate } } } moveStats { san games } }
}`;

export default function () {
  const fen = FENS[Math.floor(Math.random() * FENS.length)];
  // A population of 300 users, so the sign-in cache behaves as with many people.
  const res = http.post(`${TARGET}/graphql`, JSON.stringify({ query: QUERY, variables: { fen } }), {
    headers: { "content-type": "application/json", authorization: `Bearer ${tokens[Math.floor(Math.random() * tokens.length)]}` },
    timeout: "10s",
  });
  const body = res.status === 200 ? res.json() : null;
  const p = body && body.data && body.data.position;
  check(res, { ok: () => !!p && !body.errors });
  // Every explorer position has data in all three sources: an empty one means the API gave up on it.
  degraded.add(!p || !p.cachedEval || !p.moveStats || p.moveStats.length === 0 || !p.book || p.book.length === 0);
}

export function handleSummary(d) {
  const m = d.metrics;
  const t = m.http_req_duration.values;
  const r = {
    step: "explorer", asked: RATE, achieved: +m.http_reqs.values.rate.toFixed(1),
    p50: Math.round(t.med), p95: Math.round(t["p(95)"]), p99: Math.round(t["p(99)"]),
    failed: +m.http_req_failed.values.rate.toFixed(4), degraded: +(m.degraded ? m.degraded.values.rate : 0).toFixed(4),
    dropped: m.dropped_iterations ? m.dropped_iterations.values.count : 0,
  };
  return { stdout: "RESULT " + JSON.stringify(r) + "\n" };
}
