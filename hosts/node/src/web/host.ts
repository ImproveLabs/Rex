import {
  configureWebEvents,
  rexWebAddListener,
  rexWebDeliverEvent,
  rexWebRustObserver,
} from "./events.ts";
import {
  rexWebAddRefClosure,
  rexWebCallClosure,
  rexWebReleaseClosure,
  rexWebRetainClosure,
} from "./closures.ts";
import type { ObservedHook } from "./events.ts";

export type PlatformMember =
  | ((...args: unknown[]) => unknown)
  | ((...args: unknown[]) => Promise<unknown>);

export type PlatformHalf = Record<string, Record<string, PlatformMember>>;

function packInvokeArgs(args: unknown[]): unknown {
  if (args.length === 0) return [];
  return args.length === 1 ? [args[0]] : args;
}

let ready = false;
let wasmInvoke: ((module: string, member: string, args: unknown) => unknown) | null = null;
let wasmInvokeAsync:
  | ((module: string, member: string, args: unknown) => Promise<unknown>)
  | null = null;
let wasmDeliverRustEvent:
  | ((module: string, event: string, payload: unknown) => void)
  | null = null;
let platform: PlatformHalf = {};
let observedHook: ObservedHook | null = null;

export function configureWebHost(options: {
  invoke: (module: string, member: string, args: unknown) => unknown;
  invokeAsync?: (module: string, member: string, args: unknown) => Promise<unknown>;
  deliverRustEvent?: (module: string, event: string, payload: unknown) => void;
  disposeObject?: (typeName: string, handle: number) => void;
  callRustSyncClosure?: (id: number, args: unknown) => unknown;
  platform?: PlatformHalf;
  onObserved?: ObservedHook;
}) {
  wasmInvoke = options.invoke;
  wasmInvokeAsync = options.invokeAsync ?? null;
  wasmDeliverRustEvent = options.deliverRustEvent ?? null;
  wasmDisposeObject = options.disposeObject ?? null;
  wasmRustSyncClosure = options.callRustSyncClosure ?? null;
  platform = options.platform ?? {};
  observedHook = options.onObserved ?? null;
  configureWebEvents(
    observedHook,
    wasmDeliverRustEvent
      ? (module, event, payload) => wasmDeliverRustEvent!(module, event, payload)
      : null,
  );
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
  ...args: unknown[]
): Promise<unknown> {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REX_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(...args);
  return out instanceof Promise ? out : out;
}

export function rexWebPlatformInvoke(module: string, member: string, ...args: unknown[]): unknown {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REX_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(...args);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`${module}.${member} is async; use the async invoke path`), {
      code: "ERR_REX_WEB_ASYNC_REQUIRED",
    });
  }
  return out;
}

/** Called from wasm imports (RexWebHost). */
export const RexWebHost = {
  rex_web_platform_invoke(module: string, member: string, args: unknown) {
    const unpacked = Array.isArray(args) ? args : args === undefined ? [] : [args];
    return rexWebPlatformInvoke(module, member, ...unpacked);
  },
  rex_web_platform_invoke_async(module: string, member: string, args: unknown) {
    const unpacked = Array.isArray(args) ? args : args === undefined ? [] : [args];
    return rexWebPlatformInvokeAsync(module, member, ...unpacked);
  },
  rex_web_deliver_event(module: string, event: string, payload: unknown) {
    rexWebDeliverEvent(module, event, payload);
  },
  rex_web_deliver_rust_event(module: string, event: string, payload: unknown) {
    const deliver = wasmDeliverRustEvent;
    if (!deliver) {
      throw Object.assign(new Error("rexWebReady did not configure rust event delivery"), {
        code: "ERR_REX_WEB_EVENT",
      });
    }
    deliver(module, event, payload);
  },
  rex_web_rust_observer(module: string, event: string, delta: number) {
    rexWebRustObserver(module, event, delta);
  },
  rex_web_host_retain_closure(callback: (...args: unknown[]) => unknown) {
    return rexWebRetainClosure((packed: unknown) => {
      const args = Array.isArray(packed) ? packed : [packed];
      return callback(...args);
    });
  },
  rex_web_host_release_closure(id: number) {
    rexWebReleaseClosure(id);
  },
  rex_web_host_addref_closure(id: number) {
    rexWebAddRefClosure(id);
  },
  rex_web_call_closure_sync(id: number, args: unknown) {
    const out = rexWebCallClosure(id, args);
    if (out instanceof Promise) {
      throw Object.assign(new Error("async closure used from a sync Rust call"), {
        code: "ERR_REX_WEB_CLOSURE",
      });
    }
    return out;
  },
  rex_web_call_closure_async(id: number, args: unknown) {
    return Promise.resolve(rexWebCallClosure(id, args));
  },
  rex_web_call_rust_sync_closure(id: number, args: unknown) {
    const call = wasmRustSyncClosure;
    if (!call) {
      throw Object.assign(new Error("rexWebReady did not configure rust sync closures"), {
        code: "ERR_REX_WEB_CLOSURE",
      });
    }
    return call(id, args);
  },
};

let wasmRustSyncClosure: ((id: number, args: unknown) => unknown) | null = null;

export function rexWebInvoke(module: string, member: string, ...args: unknown[]) {
  assertReady();
  return wasmInvoke!(module, member, packInvokeArgs(args));
}

export async function rexWebInvokeAsync(module: string, member: string, ...args: unknown[]) {
  assertReady();
  if (wasmInvokeAsync) return wasmInvokeAsync(module, member, packInvokeArgs(args));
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
  listener: (payload: unknown) => void,
) {
  return rexWebAddListener(module, event, listener);
}