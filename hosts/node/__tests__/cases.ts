// The host's test cases, shared by the `bun test` runner (host.test.ts) and Node's test runner
// (host.node-test.ts). Each case throws on failure. Fixtures: `bun scripts/fixtures.ts`.
import assert from "node:assert/strict";
import { copyFileSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { hostStats, loadRexLibrary, requireRexModule } from "../src/index.ts";

const fixtures = join(import.meta.dirname, "fixtures");
const nodeFixture = join(fixtures, "libRexNodeFixture.dylib");
// rex-apple's Rust end-to-end fixture, built again with its Node half (fixture/, target RexAppleFixtureNode).
const appleFixture = join(fixtures, "libRexAppleFixture.dylib");

// biome-ignore lint: module objects are typed by generated declarations elsewhere; here, loosely.
type Any = any;

const everything = (): Any => loadRexLibrary(nodeFixture).module("Everything");
const clipboard = (): Any => loadRexLibrary(appleFixture).module("Clipboard");
const mainThread = (): Any => loadRexLibrary(appleFixture).module("MainThread");

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

async function until(condition: () => boolean, ms = 2000): Promise<void> {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error("timed out");
    await sleep(2);
  }
}

function thrown(run: () => unknown): Any {
  try {
    run();
  } catch (error) {
    return error;
  }
  throw new Error("expected a throw");
}

function gc() {
  const bun = (globalThis as Any).Bun;
  if (bun) bun.gc(true);
  else (globalThis as Any).gc?.();
}

const runtime = (globalThis as Any).Bun ? "bun" : "node";

export const cases: Record<string, () => unknown | Promise<unknown>> = {
  "Apple spike fixture: calls, records, enums, optionals, getters": () => {
    const clip = clipboard();
    assert.equal(clip.add(2, 40), 42);
    assert.equal(clip.scale(1.5, 2), 3);
    clip.write("hello");
    assert.equal(clip.read(), "hello");
    assert.equal(clip.echo("e"), "e");
    assert.equal(clip.format("<b>"), "rich-text");
    assert.equal(clip.format("b"), "plain");
    const item = { text: "a", tags: ["x", "y"], pinned: true, score: null };
    assert.deepEqual(clip.roundTrip(item), item);
    clip.store({ text: "b", tags: ["y"], pinned: false, score: 0.5 });
    assert.deepEqual(clip.items("y").map((i: Any) => i.text), ["b"]);
    assert.equal(clip.ready, true);
    assert.equal(typeof clip.changeCount, "number");
  },

  "main actor: an async @MainActor member starts in place on the JavaScript (main) thread, with no pump": async () => {
    // Bun and Node never drain the main queue on their own. The task of an async @MainActor member starts on the
    // main actor at once, so a body that doesn't suspend finishes during the call; one that went through the
    // global executor first would wait for a main-queue drain that never comes.
    const timeout = new Promise((_, reject) => setTimeout(() => reject(new Error("the member waited for a main-queue drain")), 2000));
    assert.equal(await Promise.race([mainThread().isMainThread(), timeout]), true);
    assert.equal(typeof (await Promise.race([mainThread().currentTitle(), timeout])), "string");
  },
  "main actor: a sync @MainActor member runs in place from the JavaScript (main) thread": () => {
    assert.equal(typeof mainThread().peekTitle(), "string");
  },
  "Apple spike fixture: thrown errors carry Expo's code": async () => {
    const clip = clipboard();
    clip.clearAndNotify();
    const error = thrown(() => clip.mustRead());
    assert.equal(error.code, "ERR_CLIPBOARD_EMPTY");
    assert.match(error.message, /^Calling the 'mustRead' function has failed\n→ Caused by: The clipboard is empty/);
    const rejected = await clip.pick(1).then(undefined, (e: Any) => e);
    assert.equal(rejected.code, "ERR_NOTHING_TO_PICK");
    assert.equal(rejected.message, "Nothing to pick");
    clip.write("picked");
    assert.equal(await clip.pick(1), "picked");
  },

  "Apple spike fixture: events, and hooks that follow the listener count": async () => {
    const clip = clipboard();
    const before = clip.hooks.length;
    const changes: Any[] = [];
    let cleared = 0;
    const a = clip.addListener("changed", (change: Any) => changes.push(change));
    const b = clip.addListener("changed", () => {});
    const c = clip.addListener("cleared", (...args: unknown[]) => {
      assert.equal(args.length, 0);
      cleared++;
    });
    clip.write("one");
    clip.clearAndNotify();
    await until(() => changes.length === 1 && cleared === 1);
    assert.equal(changes[0].text, "one");
    a.remove();
    assert.deepEqual(clip.hooks.slice(before), ["start:changed", "start:cleared"]);
    b.remove();
    c.remove();
    assert.deepEqual(clip.hooks.slice(before), ["start:changed", "start:cleared", "stop:changed", "stop:cleared"]);
  },

  "Apple spike fixture: cancellation through an AbortSignal": async () => {
    const clip = clipboard();
    const before = clip.cancellations;
    const controller = new AbortController();
    const call = clip.pick(10_000, { signal: controller.signal });
    controller.abort(new Error("stop"));
    const error = await call.then(undefined, (e: Any) => e);
    assert.equal(error.message, "stop");
    await until(() => clip.cancellations === before + 1);
    // The call stays pending in the host until Swift's completion (REX_CANCELLED) releases its task.
    await until(() => hostStats().pending === 0);
    // An already aborted signal never starts the call.
    const early = await clip.pick(1, { signal: AbortSignal.abort() }).then(undefined, (e: Any) => e);
    assert.equal(early.name, "AbortError");
  },

  "every scalar width through the direct ABI (libffi)": () => {
    const e = everything();
    assert.equal(e.add(2, 3), 5);
    assert.equal(e.add(2n, 3), 5);
    assert.equal(e.noop(), undefined);
    assert.equal(e.negate(-128 + 1), 127);
    assert.equal(e.wide(21n), 42n);
    assert.equal(e.wide(21), 42n);
    assert.equal(e.unsignedMax(), 18446744073709551615n);
    assert.equal(e.isPositive(0.5), true);
    assert.equal(e.isPositive(-0.5), false);
    assert.equal(e.half(3), 1.5);
    assert.equal(e.flip(false), true);
    // Eleven scalars of eight widths plus the instance: some go on the stack.
    assert.equal(e.mix(-1, 255, -300, 65535, -70000, 4000000000, -5n, 6n, 0.5, 0.25, true), -1 + 255 - 300 + 65535 - 70000 + 4000000000 - 5 + 6 + 0.75 + 1000);
    assert.equal(e.bigInt64(), 1n << 60n);
  },

  "every buffer type: strings, bytes, URLs, dates, optionals, arrays, sets, maps, records, enums": () => {
    const e = everything();
    assert.equal(e.echo("héllo 👋"), "héllo 👋");
    assert.equal(e.echo(""), "");
    assert.equal(e.echo("x".repeat(100_000)).length, 100_000);
    assert.deepEqual([...e.reversed(new Uint8Array([1, 2, 3]))], [3, 2, 1]);
    assert.ok(e.reversed(new Uint8Array([])) instanceof Uint8Array);
    assert.equal(e.child("file:///tmp/", "a b"), "file:///tmp/a%20b");
    assert.equal(e.later(new Date(1000), 1).getTime(), 2000);
    assert.equal(e.later(1000, 1).getTime(), 2000);
    assert.equal(e.later("1970-01-01T00:00:01.000Z", 2).getTime(), 3000);
    assert.equal(e.maybe(null), null);
    assert.equal(e.maybe(undefined), null);
    assert.equal(e.maybe(4), 40);
    assert.deepEqual(e.sorted([3, 1, 2]), [1, 2, 3]);
    assert.deepEqual(e.sorted(7), [7], "Expo's arrayized single value");
    const set = e.unique(new Set(["a", "b"]));
    assert.ok(set instanceof Set);
    assert.deepEqual([...set].sort(), ["a", "b"]);
    assert.deepEqual([...e.unique(["a", "a", "b"])].sort(), ["a", "b"]);
    assert.deepEqual(e.counts(["a", "b", "a"]), { a: 2, b: 1 });
    assert.deepEqual(e.nested({ k: ["circle", null, "the-square"] }), { k: ["circle", null, "the-square"] });
    assert.equal(e.kind("the-square"), "the-square");
    assert.equal(e.kind("nope"), null);
    assert.equal(e.optionalTail("a"), "a|nil|nil");
    assert.equal(e.optionalTail("a", "b"), "a|b|nil");
    assert.equal(e.optionalTail("a", null, 3), "a|nil|3");
    const shape = {
      name: "s",
      kind: "the-square",
      origin: { x: 1, y: 2 },
      corners: [{ x: 0, y: 0 }, { x: 3.5, y: -1 }],
      label: null,
      weight: 1.5,
      id: 7n,
      tags: new Set(["t"]),
      attributes: { a: 1, b: 2 },
      payload: new Uint8Array([9, 8]),
      created: new Date(1234),
      link: "https://example.com/a?b=c",
    };
    assert.deepEqual(e.roundTrip(shape), shape);
    const { label, link, ...required } = shape;
    assert.deepEqual(e.roundTrip(required), { ...shape, label: null, link: null }, "missing optional fields are nil");
  },

  "getters: direct, buffer, and a second module in the same library": () => {
    const e = everything();
    assert.equal(e.version, "1.0");
    const before = e.counter;
    e.increment();
    assert.equal(e.counter, before + 1);
    assert.ok(Array.isArray(e.hooks));
    const counter: Any = loadRexLibrary(nodeFixture).module("Counter");
    const start = counter.current;
    assert.equal(counter.increment(5), start + 5);
    assert.equal(requireRexModule("Counter"), counter);
  },

  "an error from each kind of member": async () => {
    const e = everything();
    const coded = thrown(() => e.fail("E_CODE", "boom"));
    assert.equal(coded.code, "E_CODE");
    assert.equal(coded.message, "Calling the 'fail' function has failed\n→ Caused by: boom");
    assert.equal(thrown(() => e.failTyped()).code, "ERR_FIXTURE");
    const plain = thrown(() => e.failPlain());
    assert.equal(plain.code, "ERR_UNKNOWN");
    assert.match(plain.message, /A plain Swift error/);
    const getter = thrown(() => e.failing);
    assert.equal(getter.code, "ERR_FIXTURE");
    assert.match(getter.message, /^Getting the 'failing' property has failed/);
    const rejected = await e.asyncFail("E_ASYNC").then(undefined, (x: Any) => x);
    assert.equal(rejected.code, "E_ASYNC");
    assert.equal(rejected.message, "async failure");
    // A value Expo would refuse: an Int beyond 2^53, from a direct and from a buffer member.
    assert.equal(thrown(() => e.big()).code, "ERR_INTEGER_OUT_OF_RANGE");
    // Argument errors: arity, type, range, enum, record field, from each ABI.
    assert.equal(thrown(() => e.add(1)).code, "ERR_INVALID_ARGS_NUMBER");
    assert.equal(thrown(() => e.add(1, 2, 3)).code, "ERR_INVALID_ARGS_NUMBER");
    assert.equal(thrown(() => e.add(1.5, 2)).code, "ERR_INTEGER_OUT_OF_RANGE");
    assert.equal(thrown(() => e.negate(200)).code, "ERR_INTEGER_OUT_OF_RANGE");
    assert.equal(thrown(() => e.flip("yes")).code, "ERR_ARGUMENT_CAST");
    assert.equal(thrown(() => e.echo(5)).code, "ERR_ARGUMENT_CAST");
    assert.equal(thrown(() => e.reversed([1, 2])).code, "ERR_ARGUMENT_CAST");
    assert.equal(thrown(() => e.later("not a date", 1)).code, "ERR_INVALID_DATE");
    const kind = thrown(() => e.nested({ k: ["triangle"] }));
    assert.equal(kind.code, "ERR_ARGUMENT_CAST");
    assert.match(kind.message, /argument 'value' of nested key 'k' element 0 must be one of/);
    const field = thrown(() => e.roundTrip({ name: "s" }));
    assert.equal(field.code, "ERR_MISSING_FIELD");
    assert.match(field.message, /field 'kind' of Shape is required/);
    const asyncArgument = await e.asyncEcho(5).then(undefined, (x: Any) => x);
    assert.equal(asyncArgument.code, "ERR_ARGUMENT_CAST");
    const asyncArity = await e.delay().then(undefined, (x: Any) => x);
    assert.equal(asyncArity.code, "ERR_INVALID_ARGS_NUMBER");
    assert.equal(hostStats().pending, 0);
  },

  "async calls: concurrent, in any completion order": async () => {
    const e = everything();
    const delays = Array.from({ length: 200 }, (_, i) => (i * 7) % 23);
    const results = await Promise.all(delays.map((ms) => e.delay(ms)));
    assert.deepEqual(results, delays);
    const echoes = await Promise.all(Array.from({ length: 2000 }, (_, i) => e.asyncEcho(`m${i}`)));
    assert.equal(echoes[1999], "m1999");
    assert.equal(hostStats().pending, 0);
    assert.equal(hostStats().alive, 0);
  },

  "cancellation: abort before, during, and after completion": async () => {
    const e = everything();
    const before = e.cancellations;
    const controllers = Array.from({ length: 20 }, () => new AbortController());
    const calls = controllers.map((c) => e.waitForCancel({ signal: c.signal }).then(undefined, (x: Any) => x));
    await sleep(5);
    for (const c of controllers) c.abort();
    const errors = await Promise.all(calls);
    assert.ok(errors.every((x: Any) => x.name === "AbortError"));
    await until(() => e.cancellations === before + 20);
    const done = new AbortController();
    assert.equal(await e.delay(1, { signal: done.signal }), 1);
    done.abort();
    await until(() => hostStats().pending === 0);
    assert.equal(hostStats().alive, 0);
    assert.equal((await e.delay(1, { signal: AbortSignal.abort("why") }).then(undefined, (x: Any) => x)), "why");
    assert.equal((await e.delay(1, 5).then(undefined, (x: Any) => x)).code, "ERR_ARGUMENT_CAST");
  },

  "events from this thread and from another, delivered on the JavaScript thread": async () => {
    const e = everything();
    const ticks: Any[] = [];
    let pings = 0;
    const tick = e.addListener("tick", (t: Any) => ticks.push(t));
    const ping = e.addListener("ping", () => pings++);
    e.emitTicks(3, false);
    assert.equal(ticks.length, 0, "never inside the call, as Expo schedules events");
    e.ping();
    e.emitTicks(1000, true);
    await until(() => ticks.length === 1003 && pings === 1);
    assert.deepEqual(ticks[0], { index: 0, label: "t0" });
    assert.equal(e.listenerCount("tick"), 1);
    tick.remove();
    ping.remove();
    tick.remove();
    assert.equal(e.listenerCount("tick"), 0);
    assert.equal(hostStats().subscriptions, 0);
    assert.equal(hostStats().sinks, 0);
  },

  "a listener removed during delivery is not called again, and others still are": async () => {
    const e = everything();
    const calls: string[] = [];
    let second: Any;
    const first = e.addListener("tick", () => {
      calls.push("first");
      second.remove();
      first.remove();
    });
    second = e.addListener("tick", () => calls.push("second"));
    const third = e.addListener("tick", () => calls.push("third"));
    e.emitTicks(2, false);
    await until(() => calls.filter((c) => c === "third").length === 2);
    assert.deepEqual(calls, ["first", "third", "third"]);
    third.remove();
    assert.equal(hostStats().subscriptions, 0);
    // Removing the last listener while events from another thread are still arriving.
    const seen: number[] = [];
    const sub = e.addListener("tick", (t: Any) => {
      seen.push(t.index);
      if (seen.length === 10) sub.remove();
    });
    e.emitTicks(5000, true);
    await sleep(100);
    assert.equal(seen.length, 10);
    assert.equal(hostStats().subscriptions, 0);
  },

  "hooks follow the JavaScript listener count": () => {
    const e = everything();
    const start = e.hooks.length;
    const a = e.addListener("tick", () => {});
    const b = e.addListener("tick", () => {});
    a.remove();
    assert.deepEqual(e.hooks.slice(start), ["start:tick"]);
    b.remove();
    const c = e.addListener("tick", () => {});
    e.removeAllListeners("tick");
    assert.deepEqual(e.hooks.slice(start), ["start:tick", "stop:tick", "start:tick", "stop:tick"]);
    // An event name the module doesn't declare is JavaScript only (emit), as in Expo.
    const got: unknown[] = [];
    const local = e.addListener("local", (x: unknown) => got.push(x));
    e.emit("local", 1);
    local.remove();
    assert.deepEqual(got, [1]);
    assert.equal(c.remove(), undefined);
  },

  "two libraries, each with its own RexCore, in one process": () => {
    const e = everything();
    const clip = clipboard();
    clip.write("both");
    assert.equal(e.add(1, 1) + clip.add(1, 1), 4);
    assert.equal(clip.read(), "both");
    assert.notEqual(loadRexLibrary(nodeFixture), loadRexLibrary(appleFixture));
    assert.equal(loadRexLibrary(nodeFixture), loadRexLibrary(nodeFixture));
  },

  "a stale manifest: the drift check names the member and nothing crashes": () => {
    const directory = mkdtempSync(join(tmpdir(), "rex-node-drift-"));
    const copy = join(directory, "libRexNodeFixture.dylib");
    copyFileSync(nodeFixture, copy);
    const pristine = readFileSync(nodeFixture.replace(".dylib", ".rex.json"), "utf8");
    const manifest = JSON.parse(pristine);
    const module = manifest.exports.modules.find((m: Any) => m.name === "Everything");
    module.rex.signature = module.rex.signature.replace("add(a:Int,b:Int)->Int[direct]", "add(a:Int,b:Int,c:Int)->Int[direct]");
    writeFileSync(join(directory, "libRexNodeFixture.rex.json"), JSON.stringify(manifest));
    const error = thrown(() => loadRexLibrary(copy));
    assert.equal(error.code, "ERR_REX_DRIFT");
    assert.match(error.message, /Rex module 'Everything': the Swift member 'add\(a:Int,b:Int\)->Int\[direct\]' differs from 'add\(a:Int,b:Int,c:Int\)->Int\[direct\]'/);
    // A record layout that changed, and a library that is not a Rex library.
    const layout = JSON.parse(pristine);
    const original = layout.exports.modules.find((m: Any) => m.name === "Everything");
    original.rex.signature = original.rex.signature.replace("layout record Point{x:Double,y:Double}", "layout record Point{x:Double,y:Double,z:Double}");
    writeFileSync(join(directory, "libRexNodeFixture.rex.json"), JSON.stringify(layout));
    const copy2 = join(directory, "libRexNodeFixture2.dylib");
    copyFileSync(nodeFixture, copy2);
    assert.match(thrown(() => loadRexLibrary(copy2, { manifest: layout })).message, /layout record Point/);
    assert.equal(thrown(() => loadRexLibrary(join(directory, "missing.dylib"), { manifest: {} })).code, "ERR_REX_LIBRARY_NOT_FOUND");
    // The fixture still works.
    assert.equal(everything().add(1, 2), 3);
  },

  "100k mixed calls with no growth in memory": async () => {
    const e = everything();
    const shape = { name: "s", kind: "circle", origin: { x: 1, y: 2 }, corners: [], weight: 1, id: 1n, tags: [], attributes: {}, payload: new Uint8Array(4), created: new Date(0) };
    const round = async (n: number) => {
      for (let i = 0; i < n; i++) {
        e.add(i, 1);
        e.echo("sixteen bytes!!!");
        if (i % 4 === 0) e.roundTrip(shape);
        if (i % 8 === 0) e.counts(["a", "b"]);
        if (i % 100 === 0) await Promise.all([e.asyncEcho("x"), e.delay(0)]);
        if (i % 1000 === 0) {
          try {
            e.fail("E", "m");
          } catch {}
        }
      }
    };
    await round(20_000);
    gc();
    await sleep(50);
    gc();
    const before = process.memoryUsage().rss;
    await round(100_000);
    gc();
    await sleep(50);
    gc();
    const after = process.memoryUsage().rss;
    const growth = (after - before) / 1024 / 1024;
    console.log(`  [${runtime}] RSS before ${(before / 1048576).toFixed(1)} MB, after 100k mixed calls ${(after / 1048576).toFixed(1)} MB (${growth >= 0 ? "+" : ""}${growth.toFixed(1)} MB)`);
    assert.ok(growth < 8, `RSS grew by ${growth.toFixed(1)} MB`);
    assert.equal(hostStats().pending, 0);
  },

  "the event loop: pending calls keep it alive, nothing else does, and exit is clean": () => {
    const index = join(import.meta.dirname, "../src/index.ts");
    const run = (source: string) => {
      const script = join(mkdtempSync(join(tmpdir(), "rex-node-exit-")), "script.ts");
      writeFileSync(script, `import { loadRexLibrary, hostStats } from ${JSON.stringify(index)};\nconst e = loadRexLibrary(${JSON.stringify(nodeFixture)}).module("Everything");\n${source}`);
      const started = Date.now();
      const result = spawnSync(process.execPath, [script], { encoding: "utf8", timeout: 20_000 });
      return { ...result, ms: Date.now() - started };
    };
    // A pending call keeps the process alive until it settles; then the process exits by itself.
    const pending = run(`e.delay(300).then((v) => console.log("resolved", v));`);
    assert.equal(pending.status, 0, pending.stderr);
    assert.match(pending.stdout, /resolved 300/);
    // Released listeners and settled calls don't hold it.
    const released = run(`const s = e.addListener("tick", () => {}); e.emitTicks(100000, true); s.remove(); const c = new AbortController(); e.waitForCancel({ signal: c.signal }).catch(() => console.log("aborted")); c.abort(); console.log(JSON.stringify(hostStats()));`);
    assert.equal(released.status, 0, released.stderr);
    assert.match(released.stdout, /aborted/);
    assert.ok(released.ms < 10_000, `took ${released.ms} ms`);
    // Exiting with calls in flight and events streaming from another thread is not a crash.
    const busy = run(`e.addListener("tick", () => {}); e.emitTicks(1000000, true); for (let i = 0; i < 100; i++) e.delay(5); e.waitForCancel(); setTimeout(() => process.exit(0), 30);`);
    assert.equal(busy.status, 0, `exit ${busy.status} ${busy.signal} ${busy.stderr.slice(-2000)}`);
    // A live listener keeps the loop alive, like any event source; removing it lets the process end.
    const listening = run(`const s = e.addListener("tick", () => {}); setTimeout(() => { s.remove(); console.log("removed"); }, 200);`);
    assert.equal(listening.status, 0, listening.stderr);
    assert.match(listening.stdout, /removed/);
  },
};
