// Copied to the throwaway app's server/ directory: synthetic knowledge rows, test positions, users and tokens.
import { readFileSync, writeFileSync } from "node:fs";
import { describePosition, encodeMove16, positionKey, positionKeyToDb } from "@chess/core";
import { randomUUID } from "node:crypto";
import { resolveTokenKeys } from "./src/app.js";
import { signAccessToken } from "./src/auth/tokens.js";
import { loadConfig } from "./src/config.js";
import { createPool } from "./src/db/pool.js";

const config = loadConfig();
if (!config.databaseUrl.includes("127.0.0.1:5599/")) throw new Error("seed only runs against the throwaway database");
const db = createPool(config.databaseUrl, 4);
const out = process.env.OUT_DIR!;

await db.query("INSERT INTO knowledge.engine (name) VALUES ('FakeFish') ON CONFLICT DO NOTHING");
await db.query("INSERT INTO knowledge.book (name) VALUES ('loadtest') ON CONFLICT DO NOTHING");
const engine = (await db.query("SELECT id FROM knowledge.engine WHERE name = 'FakeFish'")).rows[0].id;
const source = (await db.query("SELECT id FROM knowledge.eval_source WHERE name = 'precompute'")).rows[0].id;
const book = (await db.query("SELECT id FROM knowledge.book WHERE name = 'loadtest'")).rows[0].id;

// Filler, so the indexes have a realistic depth.
const KEY = "(random() * 1.8e19 - 9e18)::bigint";
await db.query(
  `INSERT INTO knowledge.position_eval (position_key, pv, score_cp, depth, nodes, time_ms, compute_score, engine_id, source_id)
   SELECT ${KEY}, '{796,3364}', 20, 30, 5000000, 5000, 100, ${engine}, ${source} FROM generate_series(1, 3000000) ON CONFLICT DO NOTHING`,
);
await db.query(
  `INSERT INTO knowledge.reference_move_stats (position_key, move, games, white_wins, draws, black_wins, avg_elo)
   SELECT ${KEY}, 796, 10, 4, 3, 3, 2400 FROM generate_series(1, 3000000) ON CONFLICT DO NOTHING`,
);

// The positions the explorer asks for, with data in every source.
const script = readFileSync(process.env.API_JS!, "utf8");
const fens = JSON.parse(script.slice(script.indexOf("const FENS = [") + 13, script.indexOf("];", script.indexOf("const FENS = [")) + 1)) as string[];
for (const fen of fens) {
  const key = positionKeyToDb(positionKey(fen));
  const legal = describePosition(fen).legalMoves.slice(0, 6);
  await db.query(
    `INSERT INTO knowledge.position_eval (position_key, pv, score_cp, depth, nodes, time_ms, compute_score, engine_id, source_id)
     VALUES ($1, $2, 25, 32, 9000000, 9000, 200, $3, $4) ON CONFLICT DO NOTHING`,
    [key, [encodeMove16(legal[0]!.uci)], engine, source],
  );
  for (const [i, m] of legal.entries()) {
    const move = encodeMove16(m.uci);
    await db.query(
      "INSERT INTO knowledge.reference_move_stats VALUES ($1, $2, $3, $4, $5, $6, 2450) ON CONFLICT DO NOTHING",
      [key, move, 600 - i * 80, 200, 200, 200 - i * 80],
    );
    await db.query("INSERT INTO knowledge.book_move VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING", [book, key, move, 100 - i * 10]);
  }
}
await db.query("ANALYZE");

// Fresh positions for the analysis journey: random games of 8 to 40 half-moves.
const START = fens[0]!;
const analysis = new Set<string>();
while (analysis.size < 6000) {
  let fen = START;
  const plies = 8 + Math.floor(Math.random() * 32);
  for (let i = 0; i < plies; i++) {
    const facts = describePosition(fen);
    if (facts.terminal || facts.legalMoves.length === 0) break;
    fen = facts.legalMoves[Math.floor(Math.random() * facts.legalMoves.length)]!.fenAfter;
  }
  const facts = describePosition(fen);
  if (!facts.terminal && facts.pieceCount > 7) analysis.add(fen);
}
writeFileSync(`${out}/analysis-fens.json`, JSON.stringify([...analysis]));

const keys = resolveTokenKeys(config);
const tokens: string[] = [];
for (let i = 0; i < 300; i++) {
  const email = `u${i}@loadtest.test`;
  const { rows } = await db.query(
    `INSERT INTO app.app_user (auth_subject, email, display_name, roles) VALUES ($1, $2, $2, '{user}')
     ON CONFLICT (auth_subject) DO UPDATE SET roles = EXCLUDED.roles RETURNING id`,
    [`dev:${email}`, email],
  );
  tokens.push(await signAccessToken(keys, config.tokenIssuer, { userId: String(rows[0].id), sessionId: randomUUID(), roles: ["user"], deviceId: null }, 6 * 3600));
}
writeFileSync(`${out}/tokens.json`, JSON.stringify(tokens));
await db.end();
console.log("seeded", fens.length, "explorer positions,", analysis.size, "analysis positions,", tokens.length, "users");
process.exit(0);
