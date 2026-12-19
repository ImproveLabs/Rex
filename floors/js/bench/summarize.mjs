// Picks the floor (lowest median) per operation and host from a run.mjs result.
// Usage: node bench/summarize.mjs results/<stamp>.json [--all]
import { readFileSync } from "node:fs";

const file = process.argv[2];
const all = process.argv.includes("--all");
const data = JSON.parse(readFileSync(file, "utf8"));
const fmt = (x) => (x >= 1000 ? x.toFixed(0) : x >= 100 ? x.toFixed(1) : x.toFixed(2));
const hostOf = (run, r) => {
  if (run.id === "load") return r.host;
  if (run.id.startsWith("browser")) return "firefox-wasm";
  if (run.id === "hermes") return "hermes";
  const [host] = run.id.split(" ");
  return host + (run.id.includes("wasm") ? "-wasm" : "") + (run.id.includes("--exp") ? "-exp" : "");
};
const rows = new Map();
for (const run of data.runs) {
  for (const r of run.results ?? []) {
    if (/reference/.test(r.mechanism)) continue;
    const host = hostOf(run, r);
    const key = `${r.group} | ${r.name} | ${host}`;
    (rows.get(key) ?? rows.set(key, []).get(key)).push(r);
  }
}
for (const [key, list] of [...rows].sort(([a], [b]) => a.localeCompare(b))) {
  list.sort((a, b) => a.median - b.median);
  const best = list[0];
  console.log(`${key} | FLOOR ${best.mechanism} | ${fmt(best.min)} / ${fmt(best.median)} ${best.unit}`);
  if (all) for (const r of list.slice(1)) console.log(`    ${r.mechanism} | ${fmt(r.min)} / ${fmt(r.median)}`);
}
