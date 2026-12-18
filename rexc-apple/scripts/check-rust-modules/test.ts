import { RustCounter, type RustCounterNextValueError } from "../../../crates/rexc-counter/generated/typescript/RustCounter.gen";

declare const expo: {
  modules: Record<string, any>;
};

function assert(condition: unknown, message: string): void {
  if (!condition) {
    throw new Error(message);
  }
}

function assertThrowsCode(fn: () => void, expectedCode: string): void {
  try {
    fn();
  } catch (err: any) {
    assert(
      err && err.code === expectedCode,
      `Expected error code ${expectedCode}, got ${err?.code}: ${err?.message}`
    );
    return;
  }
  throw new Error(`Expected ${expectedCode} to be thrown`);
}

// 1. Enumeration includes both Swift and Rust modules, deduplicated.
const keys = Object.keys(expo.modules);
assert(keys.includes("RustCounter"), `Missing RustCounter in ${keys.join(",")}`);
assert(keys.includes("HostProbe"), `Missing HostProbe in ${keys.join(",")}`);
assert(keys.includes("SwiftOnly"), `Missing SwiftOnly in ${keys.join(",")}`);
assert(
  keys.filter((k) => k === "Colliding").length === 1,
  `Colliding should be listed once in ${keys.join(",")}`
);

// 2. Identity & generated wrapper match.
assert(expo.modules.RustCounter === RustCounter, "RustCounter generated module identity mismatch");
assert(RustCounter.nextValue(41) === 42, "RustCounter.nextValue(41) should equal 42");
assert(RustCounter.nextValue(10, 5) === 15, "RustCounter.nextValue(10, 5) should equal 15");
assert(RustCounter.nextValue(-1, null) === 0, "RustCounter.nextValue(-1, null) should equal 0");

// 3. Stage 1 error codes.
try {
  RustCounter.nextValue(0x7fffffff, 1);
  throw new Error("expected counter overflow");
} catch (caught: unknown) {
  assert(caught instanceof Error, "overflow is an Error");
  const error = caught as RustCounterNextValueError;
  switch (error.code) {
    case "ERR_COUNTER_OVERFLOW":
      assert(error.current === 0x7fffffff && error.step === 1, "overflow kept its fields");
      assert(error.message.includes("overflow"), "overflow kept its message");
      break;
    default:
      throw new Error("unexpected counter error code");
  }
}
assertThrowsCode(() => (RustCounter as any).nextValue("bad"), "ERR_REXC_ARGUMENT");

// 4. Swift + Rust collision throws.
let collisionThrown = false;
try {
  void expo.modules.Colliding;
} catch (err: any) {
  collisionThrown = /share the same name/.test(String(err?.message ?? err));
}
assert(collisionThrown, "Accessing colliding module must throw");

// 5. Swift-only module still works alongside Rust modules.
assert(expo.modules.SwiftOnly.ping() === "swift", "SwiftOnly.ping failed");

// 6. Stage 2 Host::report: listener throwing reports uncaught error cleanly without crashing.
let listenerCount = 0;
expo.modules.HostProbe.emitSync(99, (value: number) => {
  listenerCount += 1;
  throw new Error(`listener boom ${value}`);
});

// 7. Stage 2 Host::post: async function resolves on JS thread asynchronously (never inline).
(globalThis as any).__asyncDone = false;
expo.modules.HostProbe.delayedDouble(21).then((res: number) => {
  if (res === 42 && listenerCount === 1) {
    (globalThis as any).__asyncDone = true;
  }
});
assert((globalThis as any).__asyncDone === false, "Async promise must not resolve inline");
