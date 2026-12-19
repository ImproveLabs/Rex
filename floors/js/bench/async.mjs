// Async completion from another thread, and events from another thread, in Bun and Node, backed by mitata.
// Usage: bun|node bench/async.mjs [async|events] [--filter=regexp]
import { createRequire } from "node:module";
import { benchAsync, configure, inFlight, report } from "./lib.mjs";

const require = createRequire(import.meta.url);
const root = new URL("..", import.meta.url).pathname;
const isBun = typeof Bun !== "undefined";
const host = isBun ? "bun" : "node";
const part = process.argv[2] ?? "async";
const filter = process.argv.find((a) => a.startsWith("--filter="));
configure({ filter: filter ? new RegExp(filter.slice(9)) : null });
const m = require(root + "build/floor.node");
const hasUv = m.async_open();
const libPath = root + "build/libfloor_ffi." + (process.platform === "darwin" ? "dylib" : "so");

let bun = null;
if (isBun) {
  const ffi = await import("bun:ffi");
  const lib = ffi.dlopen(libPath, {
    async_open: { args: [ffi.FFIType.function], returns: ffi.FFIType.void },
    async_start: { args: [ffi.FFIType.i32], returns: ffi.FFIType.void },
    events: { args: [ffi.FFIType.function, ffi.FFIType.i32], returns: ffi.FFIType.void },
  }).symbols;
  const pending = [];
  const done = new ffi.JSCallback((v) => pending.shift()(v), { args: ["i32"], returns: "void", threadsafe: true });
  lib.async_open(done.ptr);
  bun = { ffi, lib, start: (v) => new Promise((resolve) => { pending.push(resolve); lib.async_start(v); }) };
}

if (part === "async") {
  const one = (fn) => async (n) => { let s = 0; for (let i = 0; i < n; i++) s += await fn(i); return s; };
  const mechs = [
    ["tsfn-per-completion", m.async_tsfn],
    ["tsfn-batched-queue", m.async_batch],
    ...(hasUv ? [["uv-async-batched", m.async_uv]] : []),
    ["napi-async-work", m.async_work],
    ...(bun ? [["bun-ffi-threadsafe-cb", bun.start]] : []),
  ];
  for (const [mech, fn] of mechs) {
    if ((await fn(41)) !== 42) throw Error(mech);
    await benchAsync(`async.one-at-a-time@${host}/${mech}`, one(fn), { n: 2000 });
    await benchAsync(`async.in-flight-256@${host}/${mech}`, (n) => inFlight(fn, n, 256), { n: 20000 });
  }
  const ready = [
    ["napi-promise-resolve", m.async_ready],
    ["await-sync-result", (i) => m.add(i, 1)],
    ["promise-resolve-sync", (i) => Promise.resolve(m.add(i, 1))],
    ["async-fn-sync", async (i) => m.add(i, 1)],
  ];
  for (const [mech, fn] of ready) {
    await benchAsync(`async.ready@${host}/${mech}`, one(fn), { n: 20000 });
  }
}

if (part === "events") {
  const N = 100000;
  const i32 = new Int32Array(m.scratch);
  const run = (mode) => () => new Promise((resolve, reject) => {
    let seen = 0, sum = 0;
    const handler = (v) => { if (v !== seen) reject(Error(`order ${v} ${seen}`)); seen++; sum += v; if (seen === N) resolve(sum); };
    m.events(mode >= 2 ? (count) => { for (let k = 0; k < count; k++) handler(i32[k]); } : handler, N, mode);
  }).then((s) => { if (mode === 3) m.events_uv_done(); return s; });
  const mechs = [
    [0, "tsfn-per-event"],
    [1, "tsfn-batch-call-per-event"],
    [2, "tsfn-batch-shared-i32"],
    ...(hasUv ? [[3, "uv-async-batch-shared-i32"]] : []),
  ];
  const scratchBuf = Buffer.from(m.scratch);
  const tick = () => new Promise((resolve, reject) => {
    let seen = 0;
    m.events((count) => {
      for (let k = 0; k < count; k++) {
        const t = { index: i32[k * 4], label: scratchBuf.latin1Slice(k * 16 + 8, k * 16 + 8 + i32[k * 4 + 1]) };
        if (t.index !== seen || t.label !== "tick") reject(Error("tick"));
        if (++seen === N) resolve(seen);
      }
    }, N, 4);
  });
  if (m.has.tickEvents) {
    await benchAsync(`event.events-100k-tick@${host}/tsfn-batch-16b-slots`, tick, { n: 1, unit: "ms/100k", ms: true });
  }
  for (const [mode, mech] of mechs) {
    await benchAsync(`event.events-100k@${host}/${mech}`, run(mode), { n: 1, unit: "ms/100k", ms: true });
  }
  if (bun) {
    let resolveRun, seen = 0;
    const cb = new bun.ffi.JSCallback((v) => { if (v !== seen) throw Error("order"); if (++seen === N) resolveRun(seen); }, { args: ["i32"], returns: "void", threadsafe: true });
    await benchAsync(`event.events-100k@${host}/bun-ffi-threadsafe-per-event`, () => new Promise((r) => { seen = 0; resolveRun = r; bun.lib.events(cb.ptr, N); }), { n: 1, unit: "ms/100k", ms: true });
  }
}

m.async_close();
console.log(JSON.stringify(report({ host, version: isBun ? Bun.version : process.version, group: part })));
process.exit(0);
