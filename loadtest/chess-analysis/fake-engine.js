#!/opt/loadtest-chess/bin/node
// UCI stand-in that takes as long as asked and costs no CPU: production engines run mostly outside the API's cores.
const { Chess } = require(require.resolve("chess.js", { paths: ["/opt/loadtest-chess/app/packages/chess-core"] }));
let multipv = 1;
let moves = [];
let timers = [];
const stopTimers = () => {
  for (const t of timers) clearInterval(t);
  timers = [];
};
let running = false;
const finish = () => {
  if (!running) return;
  running = false;
  stopTimers();
  console.log("bestmove " + (moves[0] || "0000"));
};
require("node:readline")
  .createInterface({ input: process.stdin })
  .on("line", (line) => {
    if (line === "quit") process.exit(0);
    if (line === "uci") console.log("id name FakeFish 1\nuciok");
    if (line === "isready") console.log("readyok");
    if (line === "stop") finish();
    const pv = /^setoption name MultiPV value (\d+)/.exec(line);
    if (pv) multipv = Number(pv[1]);
    if (line.startsWith("position ")) {
      const m = /^position (?:startpos|fen (.+?))(?: moves (.+))?$/.exec(line);
      const chess = m && m[1] ? new Chess(m[1]) : new Chess();
      for (const u of (m && m[2] ? m[2].split(" ") : [])) chess.move({ from: u.slice(0, 2), to: u.slice(2, 4), promotion: u[4] });
      moves = chess.moves({ verbose: true }).map((x) => x.from + x.to + (x.promotion || ""));
    }
    if (line.startsWith("go")) {
      const movetime = Number((/movetime (\d+)/.exec(line) || [])[1] || 10000);
      const started = Date.now();
      running = true;
      const info = () => {
        const t = Date.now() - started;
        const depth = Math.min(40, 10 + Math.floor(t / 500));
        moves.slice(0, multipv).forEach((mv, i) =>
          console.log(`info depth ${depth} multipv ${i + 1} score cp ${30 - i * 20} nodes ${1000000 + t * 1000} time ${t} pv ${mv}`),
        );
      };
      info();
      timers.push(setInterval(info, 1000));
      timers.push(setInterval(() => { info(); finish(); }, movetime));
    }
  });
