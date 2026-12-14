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
  rex_web_invoke: (module: string, member: string, args: Uint8Array) => Uint8Array;
  rex_web_invoke_async?: (module: string, member: string, args: Uint8Array) => Promise<Uint8Array>;
  rex_web_retain_closure?: (callback: (...args: unknown[]) => unknown) => number;
  rex_web_start?: () => boolean;
};

let readyPromise: Promise<void> | null = null;

export async function rexWebReady(options: RexWebReadyOptions): Promise<void> {
  if (readyPromise) return readyPromise;
  readyPromise = load(options);
  return readyPromise;
}

async function load(options: RexWebReadyOptions) {
  const glueUrl = options.glueUrl;
  const wasmUrl = options.wasmUrl ?? glueUrl.replace(/\.js(\?.*)?$/, "_bg.wasm$1");
  const glue = (await import(glueUrl)) as WasmGlue;
  const response = await fetch(wasmUrl);
  if (!response.ok) throw new Error(`failed to fetch ${wasmUrl}: ${response.status}`);
  await glue.default(response);
  if (typeof glue.rex_web_start === "function" && !glue.rex_web_start()) {
    throw new Error("rex_web_start returned false");
  }
  configureWebHost({
    invoke: (module, member, args) => glue.rex_web_invoke(module, member, args),
    invokeAsync: glue.rex_web_invoke_async
      ? (module, member, args) => glue.rex_web_invoke_async!(module, member, args)
      : undefined,
    platform: options.platform,
  });
  // wasm-bindgen may read RexWebHost from the global object depending on target.
  (globalThis as { RexWebHost?: typeof RexWebHost }).RexWebHost = RexWebHost;
}

export { assertReady, rexWebInvoke } from "./host.ts";