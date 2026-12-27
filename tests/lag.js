// Moves the real pointer a little and back (no clicks) through the installed app, and measures what arrives.
// POINTER=<built tools/pointer_log.swift> node tests/lag.js
const S = require("../web/secure.js"), fs = require("fs"), os = require("os"), { spawn } = require("child_process");
const key = new Uint8Array(fs.readFileSync(os.homedir() + "/Library/Application Support/Handset/key"));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms)), enc = (s) => Buffer.from(s), J = (...a) => new Uint8Array(Buffer.concat(a));
let n = 0, k; const ws = new WebSocket("ws://127.0.0.1:47800/ws"); ws.binaryType = "arraybuffer";
const send = (...m) => ws.send(S.seal(k, n++, new Uint8Array(enc(JSON.stringify(m)))));
const ready = new Promise((ok) => { ws.onmessage = (e) => {
  if (k) return ok();
  const mine = new Uint8Array(16).fill(7), seed = J(key, new Uint8Array(e.data), mine);
  k = S.sha256(J(seed, enc("phone"))); ws.send(J(mine, S.seal(k, n++, new Uint8Array(enc('["hello","Lag test"]')))));
}; });
(async () => {
  await ready; const p = spawn(process.env.POINTER, ["9"]); let out = ""; p.stdout.on("data", (d) => out += d); await sleep(400);
  const pos = () => out.trim().split("\n").map((l) => l.split(" ").map(Number));
  const run = async (name, dx, count, gap, bunch) => {
    const a = pos().at(-1), t = Date.now();
    for (let i = 0; i < count; i++) { send("m", dx, 0, 16); if (i % bunch === bunch - 1) await sleep(gap); }
    await sleep(300); const l = pos(), b = l.at(-1), moves = l.filter((x) => x[0] >= t);
    console.log(name.padEnd(22), "travelled", (b[1] - a[1]).toFixed(0).padStart(5), "px, first move after", moves.length ? (moves[0][0] - t).toFixed(1) : "-", "ms, longest gap", Math.max(0, ...moves.slice(1).map((x, i) => x[0] - moves[i][0])).toFixed(0), "ms");
  };
  await run("steady right", 3, 60, 16, 1); await run("steady left", -3, 60, 16, 1);
  await run("bunched 6 right", 3, 60, 100, 6); await run("bunched 6 left", -3, 60, 100, 6);
  await run("all at once right", 3, 60, 0, 60); await run("all at once left", -3, 60, 0, 60);
  ws.close(); p.kill(); process.exit();
})();
