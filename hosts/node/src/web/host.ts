import {
  configureWebEvents,
  rexcWebAddListener,
  rexcWebDeliverEvent,
  rexcWebRustObserver,
} from "./events.ts";
import {
  rexcWebAddRefClosure,
  rexcWebCallClosure,
  rexcWebReleaseClosure,
  rexcWebRetainClosure,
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
    throw Object.assign(new Error("call rexcWebReady() before using Rexc modules on web"), {
      code: "ERR_REXC_WEB_NOT_READY",
    });
  }
}

export async function rexcWebPlatformInvokeAsync(
  module: string,
  member: string,
  ...args: unknown[]
): Promise<unknown> {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REXC_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(...args);
  return out instanceof Promise ? out : out;
}

export function rexcWebPlatformInvoke(module: string, member: string, ...args: unknown[]): unknown {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REXC_UNSUPPORTED_PLATFORM" },
    );
  }
  const out = half(...args);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`${module}.${member} is async; use the async invoke path`), {
      code: "ERR_REXC_WEB_ASYNC_REQUIRED",
    });
  }
  return out;
}

/** Called from wasm imports (RexcWebHost). */
export const RexcWebHost = {
  rexc_web_platform_invoke(module: string, member: string, args: unknown) {
    const unpacked = Array.isArray(args) ? args : args === undefined ? [] : [args];
    return rexcWebPlatformInvoke(module, member, ...unpacked);
  },
  rexc_web_platform_invoke_async(module: string, member: string, args: unknown) {
    const unpacked = Array.isArray(args) ? args : args === undefined ? [] : [args];
    return rexcWebPlatformInvokeAsync(module, member, ...unpacked);
  },
  rexc_web_deliver_event(module: string, event: string, payload: unknown) {
    rexcWebDeliverEvent(module, event, payload);
  },
  rexc_web_deliver_rust_event(module: string, event: string, payload: unknown) {
    const deliver = wasmDeliverRustEvent;
    if (!deliver) {
      throw Object.assign(new Error("rexcWebReady did not configure rust event delivery"), {
        code: "ERR_REXC_WEB_EVENT",
      });
    }
    deliver(module, event, payload);
  },
  rexc_web_rust_observer(module: string, event: string, delta: number) {
    rexcWebRustObserver(module, event, delta);
  },
  rexc_web_host_retain_closure(callback: (...args: unknown[]) => unknown) {
    return rexcWebRetainClosure((packed: unknown) => {
      const args = Array.isArray(packed) ? packed : [packed];
      return callback(...args);
    });
  },
  rexc_web_host_release_closure(id: number) {
    rexcWebReleaseClosure(id);
  },
  rexc_web_host_addref_closure(id: number) {
    rexcWebAddRefClosure(id);
  },
  rexc_web_call_closure_sync(id: number, args: unknown) {
    const out = rexcWebCallClosure(id, args);
    if (out instanceof Promise) {
      throw Object.assign(new Error("async closure used from a sync Rust call"), {
        code: "ERR_REXC_WEB_CLOSURE",
      });
    }
    return out;
  },
  rexc_web_call_closure_async(id: number, args: unknown) {
    return Promise.resolve(rexcWebCallClosure(id, args));
  },
  rexc_web_call_rust_sync_closure(id: number, args: unknown) {
    const call = wasmRustSyncClosure;
    if (!call) {
      throw Object.assign(new Error("rexcWebReady did not configure rust sync closures"), {
        code: "ERR_REXC_WEB_CLOSURE",
      });
    }
    return call(id, args);
  },
};

let wasmRustSyncClosure: ((id: number, args: unknown) => unknown) | null = null;

export function rexcWebInvoke(module: string, member: string, ...args: unknown[]) {
  assertReady();
  return wasmInvoke!(module, member, packInvokeArgs(args));
}

export async function rexcWebInvokeAsync(module: string, member: string, ...args: unknown[]) {
  assertReady();
  if (wasmInvokeAsync) return wasmInvokeAsync(module, member, packInvokeArgs(args));
  throw Object.assign(new Error("rexcWebReady did not configure async wasm invoke"), {
    code: "ERR_REXC_WEB_ASYNC",
  });
}

export function rexcWebDisposeObject(typeName: string, handle: number) {
  assertReady();
  const dispose = wasmDisposeObject;
  if (!dispose) {
    throw Object.assign(new Error("rexcWebReady did not configure object dispose"), {
      code: "ERR_REXC_WEB_OBJECT",
    });
  }
  dispose(typeName, handle);
}

let wasmDisposeObject: ((typeName: string, handle: number) => void) | null = null;

export function rexcWebAddModuleListener(
  module: string,
  event: string,
  listener: (payload: unknown) => void,
) {
  return rexcWebAddListener(module, event, listener);
}