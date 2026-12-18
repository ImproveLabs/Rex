// One benchmark process: one path (how JavaScript reaches the Swift library) in one runtime (Bun or
// Node). The orchestrator (rexc-bench.ts) starts it with its configuration in REXC_BENCH and reads one
// JSON line from stdout. Each measurement runs in batches; the orchestrator reports the median batch
// and the range.
import { loadRexcLibrary } from "../src/index.ts";

type Path = "nodeswift" | "node";

interface Config {
  path: Path;
  nodeswift: string;
  rexc: string;
  manifest: string;
  pump: string | null;
  quick: boolean;
}

export interface Measurement {
  name: string;
  unit: string;
  batches: number[];
}

const config = JSON.parse(process.env.REXC_BENCH ?? "{}") as Config;
const bun = (globalThis as { Bun?: unknown }).Bun !== undefined;
const scale = config.quick ? 0.1 : 1;

// biome-ignore lint: the paths expose the same members, untyped here.
type Any = any;

function open(path: Path): Any {
  switch (path) {
    case "nodeswift": {
      const holder = { exports: {} as Any };
      process.dlopen(holder, config.nodeswift);
      return holder.exports;
    }
    case "node":
      return loadRexcLibrary(config.rexc, { manifest: config.manifest }).module("Bench");
  }
}

const loadStarted = performance.now();
const api = open(config.path);
const loadMs = performance.now() - loadStarted;
const results: Measurement[] = [{ name: "load library (first, in process)", unit: "ms", batches: [loadMs] }];

function sync(name: string, run: () => unknown, iterations = 200_000, batches = 9) {
  iterations = Math.max(1000, Math.round(iterations * scale));
  for (let i = 0; i < iterations / 10; i++) run();
  const out: number[] = [];
  for (let b = 0; b < batches; b++) {
    const start = performance.now();
    for (let i = 0; i < iterations; i++) run();
    out.push(((performance.now() - start) * 1e6) / iterations);
  }
  results.push({ name, unit: "ns/call", batches: out });
}

async function latency(name: string, run: () => Promise<unknown>, iterations = 20_000, batches = 7) {
  iterations = Math.max(200, Math.round(iterations * scale));
  for (let i = 0; i < iterations / 10; i++) await run();
  const out: number[] = [];
  for (let b = 0; b < batches; b++) {
    const start = performance.now();
    for (let i = 0; i < iterations; i++) await run();
    out.push(((performance.now() - start) * 1000) / iterations);
  }
  results.push({ name, unit: "µs/call", batches: out });
}

async function throughput(name: string, run: () => Promise<unknown>, inFlight: number, total = 50_000, batches = 5) {
  total = Math.max(1000, Math.round(total * scale));
  const out: number[] = [];
  for (let b = 0; b < batches + 1; b++) {
    let started = 0;
    const start = performance.now();
    const lane = async () => {
      while (started < total) {
        started++;
        await run();
      }
    };
    await Promise.all(Array.from({ length: inFlight }, lane));
    const seconds = (performance.now() - start) / 1000;
    if (b > 0) out.push(total / seconds / 1000);
  }
  results.push({ name, unit: "k calls/s", batches: out });
}

async function events(name: string, count: number, batches = 5) {
  count = Math.max(1000, Math.round(count * scale));
  const out: number[] = [];
  for (let b = 0; b < batches + 1; b++) {
    let received = 0;
    let last = -1;
    const start = performance.now();
    if (config.path === "nodeswift") {
      await api.emitTicks(count, (tick: { index: number }) => {
        received++;
        last = tick.index;
      });
    } else {
      await new Promise<void>((resolve) => {
        const subscription = api.addListener("tick", (tick: { index: number }) => {
          received++;
          last = tick.index;
          if (received === count) {
            subscription.remove();
            resolve();
          }
        });
        api.emitTicks(count);
      });
    }
    const ms = performance.now() - start;
    if (received !== count || last !== count - 1) throw new Error(`${name}: ${received} events, last ${last}`);
    if (b > 0) out.push(ms);
  }
  results.push({ name, unit: "ms", batches: out });
}

const text16 = "x".repeat(16);
const text1k = "x".repeat(1024);

sync("add(1, 2)", () => api.add(1, 2));
sync("echo 16 B", () => api.echo(text16));
sync("echo 1 KB", () => api.echo(text1k));
sync("state as JSON + JSON.parse", () => JSON.parse(api.stateJSON()), 100_000);
if (config.path !== "nodeswift") sync("state as a record", () => api.stateRecord(), 100_000);

await latency("async: one at a time", () => api.asyncNoop());
await latency("async echo 16 B: one at a time", () => api.asyncEcho(text16));
for (const inFlight of [1, 16, 256]) await throughput(`async: ${inFlight} in flight`, () => api.asyncNoop(), inFlight);

if (config.pump && bun) {
  // Plain Bun runs no main run loop: pump it on every turn of the event loop while the hop is measured.
  const { pumpOnce } = await import(config.pump);
  let pumping = true;
  const loop = () => {
    pumpOnce();
    if (pumping) setImmediate(loop);
  };
  loop();
  await latency("main-actor hop: one at a time (pumped)", () => api.onMain(), 5_000, 5);
  pumping = false;
}

await events("100k events from another thread", 100_000);

const rss = process.memoryUsage().rss / 1024 / 1024;
results.push({ name: "RSS at the end", unit: "MB", batches: [rss] });

console.log(JSON.stringify({ path: config.path, runtime: bun ? `Bun ${(globalThis as Any).Bun.version}` : `Node ${process.version}`, results }));
process.exit(0);
