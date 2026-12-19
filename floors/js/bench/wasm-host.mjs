// Runs bench/wasm.mjs in Bun or Node with a worker thread.
import { readFileSync } from "node:fs";
import { configure, report } from "./lib.mjs";
import { run } from "./wasm.mjs";

const root = new URL("..", import.meta.url).pathname;
const isBun = typeof Bun !== "undefined";
const platform = isBun ? "wasm-bun" : "wasm-node";
const filter = process.argv.find((a) => a.startsWith("--filter="));
configure({ filter: filter ? new RegExp(filter.slice(9)) : null });
const workerUrl = new URL("./worker.mjs", import.meta.url);

let worker;
if (isBun) {
  worker = (url) => {
    const w = new Worker(url, { type: "module" });
    return { post: (m) => w.postMessage(m), onmessage: (f) => (w.onmessage = (e) => f(e.data)), terminate: () => w.terminate() };
  };
} else {
  const { Worker } = await import("node:worker_threads");
  worker = (url) => {
    const w = new Worker(url);
    return { post: (m) => w.postMessage(m), onmessage: (f) => w.on("message", f), terminate: () => w.terminate() };
  };
}

const info = await run({
  platform,
  floor: readFileSync(root + "build/floor.wasm"),
  jsstring: readFileSync(root + "build/jsstring.wasm"),
  tiny: readFileSync(root + "build/tiny.wasm"),
  worker,
  workerUrl,
});
console.log(JSON.stringify(report({ host: platform, version: isBun ? Bun.version : process.version, group: "wasm", ...info })));
process.exit(0);
