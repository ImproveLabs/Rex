// Module load to first call, each sample a fresh process. The timer starts inside the
// process just before the load, so process start-up is excluded; the file is in the page cache.
// Usage: node bench/load.mjs [--runs=N] [--hosts=bun,node]
import { spawnSync } from "node:child_process";

const root = new URL("..", import.meta.url).pathname;
const runs = Number(process.argv.find((a) => a.startsWith("--runs="))?.slice(7) ?? 25);
const hostsArg = process.argv.find((a) => a.startsWith("--hosts="))?.slice(8);
const hosts = hostsArg ? hostsArg.split(",") : ["bun", "node"];
const ffiExt = process.platform === "darwin" ? "dylib" : "so";
const b = (p) => JSON.stringify(root + "build/" + p);

const snippets = [
  ["napi-tiny-dlopen", `const m={exports:{}};process.dlopen(m,${b("tiny.node")});m.exports.add(1,2);`],
  ["napi-floor-dlopen", `const m={exports:{}};process.dlopen(m,${b("floor.node")});m.exports.add(1,2);`],
  ["napi-tiny-require", `require(${b("tiny.node")}).add(1,2);`],
  ["wasm-tiny-sync", `const w=new WebAssembly.Instance(new WebAssembly.Module(require("node:fs").readFileSync(${b("tiny.wasm")})));w.exports.add(1,2);`],
  ["wasm-floor-sync", `const w=new WebAssembly.Instance(new WebAssembly.Module(require("node:fs").readFileSync(${b("floor.wasm")})),{env:{imp:x=>x,sink(){}}});w.exports.add(1,2);`],
];
const bunOnly = [
  ["bun-ffi-dlopen", `const f=require("bun:ffi");const l=f.dlopen(${b("libfloor_ffi." + ffiExt)},{add:{args:["i32","i32"],returns:"i32"}});l.symbols.add(1,2);`],
];
const nodeOnly = [
  ["node-ffi-dlopen", `const f=require("node:ffi");const l=f.dlopen(${b("libfloor_ffi." + ffiExt)},{add:{arguments:["int32","int32"],return:"int32"}});l.functions.add(1,2);`],
];

const median = (xs) => {
  const s = [...xs].sort((a, c) => a - c);
  return s.length % 2 ? s[s.length >> 1] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2;
};

const cases = [];
for (const host of hosts) {
  const list = [...snippets, ...(host === "bun" ? bunOnly : nodeOnly)];
  for (const [mech, code] of list) {
    const wrapped = `const t=performance.now();${code}console.log(performance.now()-t);`;
    const samples = [];
    for (let i = 0; i < runs; i++) {
      const r = spawnSync(host, ["-e", wrapped], { encoding: "utf8" });
      const v = Number(r.stdout.trim().split("\n").at(-1));
      if (r.status !== 0 || !Number.isFinite(v)) {
        if (i === 0) console.error(host, mech, "unavailable:", r.stderr.split("\n")[0]);
        break;
      }
      samples.push(v);
    }
    if (!samples.length) continue;
    const min = Math.min(...samples);
    const med = median(samples);
    const max = Math.max(...samples);
    const mean = samples.reduce((a, x) => a + x, 0) / samples.length;
    const id = `load.first-call@${host}/${mech}`;
    cases.push({
      id,
      area: "load",
      operation: "first-call",
      platform: host,
      mechanism: mech,
      unit: "ms",
      min,
      median: med,
      mean,
      max,
      spread: max - min,
      allocs_per_op: null,
      alloc_bytes_per_op: null,
      samples: samples.length,
    });
    console.log(`${id.padEnd(48)} min ${min.toFixed(3)} ms  med ${med.toFixed(3)} ms  spread ${(max - min).toFixed(3)} ms`);
  }
}
console.log(JSON.stringify({ host: "both", group: "load", cases }));
