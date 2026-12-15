import { configureWebHost, RexWebHost, type PlatformHalf } from "./host.ts";

export interface RexWebReadyOptions {
  /** URL of the wasm-bindgen glue script (for example `.rex/web/rex_link.js`). */
  glueUrl: string;
  /** URL of the wasm file (for example `.rex/web/rex_link_bg.wasm`). Defaults from `glueUrl`. */
  wasmUrl?: string;
  /** Platform halves keyed by module name, then member JavaScript name. */
  platform?: PlatformHalf;
}

type WasmGlue = {
  default: (input?: RequestInfo | URL | Response | BufferSource | WebAssembly.Module) => Promise<unknown>;
  rex_web_invoke: (module: string, member: string, args: unknown) => unknown;
  rex_web_invoke_async?: (module: string, member: string, args: unknown) => Promise<unknown>;
  rex_web_call_rust_sync_closure?: (id: number, args: unknown) => unknown;
  rex_web_retain_closure?: (callback: (...args: unknown[]) => unknown) => number;
  rex_web_deliver_rust_event?: (module: string, event: string, payload: unknown) => void;
  rex_web_dispose_object?: (typeName: string, handle: number) => void;
  rex_web_start?: () => boolean;
  rex_web_rust_sync_closure_count?: () => number;
};

let readyPromise: Promise<void> | null = null;
let wasmRustSyncClosureCount: (() => number) | null = null;

/** Test hook: Rust-side sync closure handlers registered in wasm. */
export function rexWebRustSyncClosureTableSize() {
  return wasmRustSyncClosureCount?.() ?? 0;
}

export async function rexWebReady(options: RexWebReadyOptions): Promise<void> {
  if (!readyPromise) {
    readyPromise = load(options).catch((error) => {
      readyPromise = null;
      throw error;
    });
  }
  return readyPromise;
}

async function load(options: RexWebReadyOptions) {
  const glueUrl = options.glueUrl;
  const wasmUrl = options.wasmUrl ?? glueUrl.replace(/\.js(\?.*)?$/, "_bg.wasm$1");
  // wasm-bindgen imports read `RexWebHost` from the global object during invoke.
  (globalThis as { RexWebHost?: typeof RexWebHost }).RexWebHost = RexWebHost;
  const glue = (await import(/* @metro-ignore */ glueUrl)) as WasmGlue;
  const response = await fetch(wasmUrl);
  if (!response.ok) throw new Error(`failed to fetch ${wasmUrl}: ${response.status}`);
  await glue.default({ module_or_path: response });
  if (typeof glue.rex_web_start === "function" && !glue.rex_web_start()) {
    throw new Error("rex_web_start returned false");
  }
  configureWebHost({
    invoke: (module, member, args) => glue.rex_web_invoke(module, member, args),
    invokeAsync: glue.rex_web_invoke_async
      ? (module, member, args) => glue.rex_web_invoke_async!(module, member, args)
      : undefined,
    disposeObject: glue.rex_web_dispose_object
      ? (typeName, handle) => glue.rex_web_dispose_object!(typeName, handle)
      : undefined,
    deliverRustEvent: glue.rex_web_deliver_rust_event
      ? (module, event, payload) => glue.rex_web_deliver_rust_event!(module, event, payload)
      : undefined,
    callRustSyncClosure: glue.rex_web_call_rust_sync_closure
      ? (id, args) => glue.rex_web_call_rust_sync_closure!(id, args)
      : undefined,
    platform: options.platform,
  });
  wasmRustSyncClosureCount = glue.rex_web_rust_sync_closure_count
    ? () => glue.rex_web_rust_sync_closure_count!()
    : null;
}

export { assertReady, rexWebInvoke } from "./host.ts";