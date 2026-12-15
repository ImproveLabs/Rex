import { configureWebHost, RexWebHost, type PlatformHalf } from "./host.ts";

export type RexWebReadyOptions = {
  /** Platform halves keyed by module name, then member JavaScript name. */
  platform?: PlatformHalf;
} & (
  | {
      /** URL of the wasm-bindgen glue script (for example `.rex/web/rex_link.js`). */
      glueUrl: string;
      /** URL of the wasm file. Defaults to the sibling `_bg.wasm` file. */
      wasmUrl?: string;
      glue?: never;
      wasm?: never;
    }
  | {
      /** The namespace imported from the wasm-bindgen glue script. */
      glue: WasmGlue;
      /** Passed directly to wasm-bindgen. Use a precompiled module on Cloudflare Workers. */
      wasm: WasmInput;
      glueUrl?: never;
      wasmUrl?: never;
    }
);

type WasmInput = RequestInfo | URL | Response | BufferSource | WebAssembly.Module;

type WasmGlue = {
  default: (input: { module_or_path: WasmInput }) => Promise<unknown>;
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
  const { glue, wasm, glueUrl, wasmUrl } = options;
  const fromUrl = typeof glueUrl === "string" && glue === undefined && wasm === undefined;
  const fromImport = glue != null && wasm != null && glueUrl === undefined && wasmUrl === undefined;
  if (!fromUrl && !fromImport) {
    throw Object.assign(new TypeError("rexWebReady expects { glueUrl, wasmUrl? } or { glue, wasm }"), {
      code: "ERR_REX_WEB_OPTIONS",
    });
  }
  if (!readyPromise) {
    readyPromise = load(options).catch((error) => {
      readyPromise = null;
      throw error;
    });
  }
  return readyPromise;
}

async function loadFromUrls(glueUrl: string, wasmUrl = glueUrl.replace(/\.js(\?.*)?$/, "_bg.wasm$1")) {
  const glue = (await import(/* @metro-ignore */ glueUrl)) as WasmGlue;
  const response = await fetch(wasmUrl);
  if (!response.ok) throw new Error(`failed to fetch ${wasmUrl}: ${response.status}`);
  return { glue, wasm: response };
}

async function load(options: RexWebReadyOptions) {
  // wasm-bindgen imports read `RexWebHost` from the global object during invoke.
  (globalThis as { RexWebHost?: typeof RexWebHost }).RexWebHost = RexWebHost;
  const { glue, wasm } = options.glue ? options : await loadFromUrls(options.glueUrl, options.wasmUrl);
  await glue.default({ module_or_path: wasm });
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
