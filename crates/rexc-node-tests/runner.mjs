// Runs one of rexc-js-tests' scripts against the Node add-on, under Bun or Node, with the globals Runner.cpp installs:
// expo.modules, log, generation, now, collect, held, reports and finish.
//
//   bun runner.mjs <addon.node> <script.js> [--async]
//   node --expose-gc runner.mjs <addon.node> <script.js> [--async]
import { pathToFileURL } from "node:url";

const [addon, script, mode] = process.argv.slice(2);
const library = { exports: {} };
process.dlopen(library, addon);
const { __rexcHost: host, ...modules } = library.exports;

let reports = 0;
let failed = false;
host.onListenerError((error) => {
  reports++;
  if (!String(error?.message).includes("listener sentinel")) {
    failed = true;
    console.error(error);
  }
});

const start = process.hrtime.bigint();
Object.assign(globalThis, {
  expo: { modules },
  generation: 0,
  log: (text) => console.log(String(text)),
  now: () => Number(process.hrtime.bigint() - start),
  collect: () => (globalThis.Bun ? Bun.gc(true) : globalThis.gc()),
  held: () => host.stats().listeners,
  reports: () => reports,
});

const finished = new Promise((resolve) => {
  globalThis.finish = (error) => resolve(error || failed);
});

await import(pathToFileURL(script).href);
if (mode === "--async") {
  const timeout = setTimeout(() => {
    console.error("JS timeout");
    process.exit(1);
  }, 90_000);
  const error = await finished;
  clearTimeout(timeout);
  // The gate leaves a pending call and a live subscription, which keep the event loop alive by design.
  process.exit(error ? 1 : 0);
}
if (failed) process.exit(1);
