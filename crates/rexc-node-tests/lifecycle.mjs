// Event-loop liveness, cancellation, uncaught listener errors and environment teardown: what a Node host adds to the
// Hermes cases. Each case runs in its own process and prints "ok" when it holds.
//
//   bun lifecycle.mjs <addon.node> <case>
//   node --expose-gc lifecycle.mjs <addon.node> <case>
import { Worker, isMainThread, parentPort, workerData } from "node:worker_threads";

const [addon, name] = isMainThread ? process.argv.slice(2) : workerData;
const library = { exports: {} };
process.dlopen(library, addon);
const { Life, Manual, Throughput, __rexcHost: host } = library.exports;

function check(ok, message) {
  if (!ok) {
    console.error("failed: " + message);
    process.exit(1);
  }
}

async function until(condition, message) {
  const limit = Date.now() + 5000;
  while (!condition()) {
    check(Date.now() < limit, message);
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
}

const cases = {
  // With nothing pending and no listener held, the process exits by itself.
  async exit() {
    check(Manual.add(1, 2) === 3 && (await Manual.ready(1)) === 2, "calls");
    Life.item(3).dispose();
    console.log("ok");
  },

  // A listener Rust holds keeps the process alive until Rust releases it.
  listener() {
    let seen = 0;
    Throughput.startListener(() => seen++, 50_000);
    process.on("exit", () => console.log(seen === 50_000 ? "ok" : `failed: ${seen} events`));
  },

  // A pending call keeps the process alive; a real AbortSignal rejects it and cancels the Rust future.
  async signal() {
    const reason = await Life.item(1)
      .wait(() => {}, { signal: AbortSignal.timeout(100) })
      .catch((error) => error);
    check(reason?.name === "TimeoutError", "timeout reason " + reason);
    const controller = new AbortController();
    let pending;
    await new Promise((started) => {
      pending = Life.item(2).wait(started, { signal: controller.signal });
    });
    check(Life.pending() === 1, "future started");
    controller.abort("stop");
    check((await pending.catch((error) => error)) === "stop", "abort reason");
    await until(() => Life.pending() === 0, "aborting did not drop the Rust future");
    const already = new AbortController();
    already.abort();
    let started = false;
    const never = await Life.item(3)
      .wait(() => (started = true), { signal: already.signal })
      .catch((error) => error);
    check(never?.name === "AbortError" && !started, "an aborted signal must not start the call");
    console.log("ok");
  },

  // Without a reporter, an exception thrown by a listener is uncaught, as in an EventEmitter listener.
  uncaught() {
    process.on("uncaughtException", (error) => {
      check(error?.message === "listener sentinel", "uncaught " + error);
      console.log("ok");
      process.exit(0);
    });
    Life.emit(
      () => {},
      {
        started() {
          throw Error("listener sentinel");
        },
        stopped() {},
      },
    );
  },

  // Ending a worker's environment cancels its futures and releases its objects and listeners.
  async teardown() {
    const worker = new Worker(new URL(import.meta.url), { workerData: [addon, "hold"] });
    await new Promise((resolve, reject) => {
      worker.once("message", resolve);
      worker.once("error", reject);
    });
    check(Life.live() > 0 && Life.pending() === 1, `worker holds objects (${Life.live()}) and a future`);
    await worker.terminate();
    await until(() => Life.live() === 0 && Life.pending() === 0, `left ${Life.live()} objects, ${Life.pending()} futures`);
    console.log("ok");
  },

  // In the worker: hold objects, a subscription and a pending call, then report.
  async hold() {
    globalThis.keep = [Life.item(1), Life.shared(), Life.subscribe(() => {}, 0)];
    await new Promise((started) => {
      globalThis.pending = Life.item(2).wait(started);
    });
    parentPort.postMessage("ready");
  },
};

check(host.stats().pending === 0, "fresh scope");
await cases[name]();
