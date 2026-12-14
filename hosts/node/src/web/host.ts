import { Reader, Writer } from "./codec.ts";
import {
  configureWebEvents,
  rexWebAddListener,
  rexWebDeliverEvent,
  rexWebRustObserver,
} from "./events.ts";
import { rexWebCallClosure, rexWebReleaseClosure, rexWebRetainClosure } from "./closures.ts";
import type { ObservedHook } from "./events.ts";

export type PlatformMember =
  | ((args: Uint8Array) => Uint8Array)
  | ((args: Uint8Array) => Promise<Uint8Array>);

export type PlatformHalf = Record<string, Record<string, PlatformMember>>;

let ready = false;
let wasmInvoke: ((module: string, member: string, args: Uint8Array) => Uint8Array) | null = null;
let wasmInvokeAsync:
  | ((module: string, member: string, args: Uint8Array) => Promise<Uint8Array>)
  | null = null;
let wasmDeliverRustEvent:
  | ((module: string, event: string, payload: Uint8Array) => void)
  | null = null;
let platform: PlatformHalf = {};
let observedHook: ObservedHook | null = null;

export function configureWebHost(options: {
  invoke: (module: string, member: string, args: Uint8Array) => Uint8Array;
  invokeAsync?: (module: string, member: string, args: Uint8Array) => Promise<Uint8Array>;
  deliverRustEvent?: (module: string, event: string, payload: Uint8Array) => void;
  disposeObject?: (typeName: string, handle: number) => void;
  platform?: PlatformHalf;
  onObserved?: ObservedHook;
}) {
  wasmInvoke = options.invoke;
  wasmInvokeAsync = options.invokeAsync ?? null;
  wasmDeliverRustEvent = options.deliverRustEvent ?? null;
  wasmDisposeObject = options.disposeObject ?? null;
  platform = options.platform ?? {};
  observedHook = options.onObserved ?? null;
  configureWebEvents(observedHook);
  ready = true;
}

export function assertReady() {
  if (!ready || !wasmInvoke) {
    throw Object.assign(new Error("call rexWebReady() before using Rex modules on web"), {
      code: "ERR_REX_WEB_NOT_READY",
    });
  }
}

export async function rexWebPlatformInvokeAsync(
  module: string,
  member: string,
  args: Uint8Array,
): Promise<Uint8Array> {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REX_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(args);
  return out instanceof Promise ? out : out;
}

export function rexWebPlatformInvoke(module: string, member: string, args: Uint8Array): Uint8Array {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REX_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(args);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`${module}.${member} is async; use the async invoke path`), {
      code: "ERR_REX_WEB_ASYNC_REQUIRED",
    });
  }
  return out;
}

/** Called from wasm imports (RexWebHost). */
export const RexWebHost = {
  rex_web_platform_invoke(module: string, member: string, args: Uint8Array) {
    return rexWebPlatformInvoke(module, member, args.slice());
  },
  rex_web_platform_invoke_async(module: string, member: string, args: Uint8Array) {
    return rexWebPlatformInvokeAsync(module, member, args.slice()).then((bytes) => bytes);
  },
  rex_web_deliver_event(module: string, event: string, payload: Uint8Array) {
    // wasm-bindgen passes a view into linear memory; copy before returning to Rust.
    rexWebDeliverEvent(module, event, payload.slice());
  },
  rex_web_deliver_rust_event(module: string, event: string, payload: Uint8Array) {
    // wasm export: Rust `on_<event>` only (JavaScript listeners are separate).
    const deliver = wasmDeliverRustEvent;
    if (!deliver) {
      throw Object.assign(new Error("rexWebReady did not configure rust event delivery"), {
        code: "ERR_REX_WEB_EVENT",
      });
    }
    deliver(module, event, payload.slice());
  },
  rex_web_rust_observer(module: string, event: string, delta: number) {
    rexWebRustObserver(module, event, delta);
  },
  rex_web_host_retain_closure(callback: (...args: unknown[]) => unknown) {
    return rexWebRetainClosure((bytes) => {
      const out = callback(bytes);
      if (out instanceof Uint8Array) return out;
      if (out instanceof ArrayBuffer) return new Uint8Array(out);
      throw Object.assign(new Error("web closure must return Uint8Array"), {
        code: "ERR_REX_WEB_CLOSURE",
      });
    });
  },
  rex_web_host_release_closure(id: number) {
    rexWebReleaseClosure(id);
  },
  rex_web_call_closure_sync(id: number, args: Uint8Array) {
    const out = rexWebCallClosure(id, args.slice());
    if (out instanceof Promise) {
      throw Object.assign(new Error("async closure used from a sync Rust call"), {
        code: "ERR_REX_WEB_CLOSURE_ASYNC",
      });
    }
    return out;
  },
  rex_web_call_closure_async(id: number, args: Uint8Array) {
    return Promise.resolve(rexWebCallClosure(id, args.slice())).then((bytes) => bytes);
  },
};

export function rexWebInvoke(module: string, member: string, args: Uint8Array) {
  assertReady();
  return wasmInvoke!(module, member, args);
}

export async function rexWebInvokeAsync(module: string, member: string, args: Uint8Array) {
  assertReady();
  if (wasmInvokeAsync) return wasmInvokeAsync(module, member, args);
  throw Object.assign(new Error("rexWebReady did not configure async wasm invoke"), {
    code: "ERR_REX_WEB_ASYNC",
  });
}

export function rexWebDisposeObject(typeName: string, handle: number) {
  assertReady();
  const dispose = wasmDisposeObject;
  if (!dispose) {
    throw Object.assign(new Error("rexWebReady did not configure object dispose"), {
      code: "ERR_REX_WEB_OBJECT",
    });
  }
  dispose(typeName, handle);
}

let wasmDisposeObject: ((typeName: string, handle: number) => void) | null = null;

export function rexWebAddModuleListener(
  module: string,
  event: string,
  listener: (payload: Uint8Array) => void,
) {
  return rexWebAddListener(module, event, listener);
}

export function decodeScalarsI32(bytes: Uint8Array) {
  return new Reader(bytes).readI32();
}

export function encodeScalarsI32(value: number) {
  const w = new Writer();
  w.writeI32(value);
  return w.toUint8Array();
}