import { Reader, Writer } from "./codec.ts";

export type PlatformHalf = Record<string, Record<string, (args: Uint8Array) => Uint8Array>>;

let ready = false;
let wasmInvoke: ((module: string, member: string, args: Uint8Array) => Uint8Array) | null = null;
let platform: PlatformHalf = {};

export function configureWebHost(options: {
  invoke: (module: string, member: string, args: Uint8Array) => Uint8Array;
  platform?: PlatformHalf;
}) {
  wasmInvoke = options.invoke;
  platform = options.platform ?? {};
  ready = true;
}

export function assertReady() {
  if (!ready || !wasmInvoke) {
    throw Object.assign(new Error("call rexWebReady() before using Rex modules on web"), {
      code: "ERR_REX_WEB_NOT_READY",
    });
  }
}

export function rexWebPlatformInvoke(module: string, member: string, args: Uint8Array): Uint8Array {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(
      new Error(`${module}.${member} has no web implementation`),
      { code: "ERR_REX_UNSUPPORTED_PLATFORM" },
    );
  }
  return half(args);
}

/** Called from wasm imports (RexWebHost). */
export const RexWebHost = {
  rex_web_platform_invoke(module: string, member: string, args: Uint8Array) {
    return rexWebPlatformInvoke(module, member, args);
  },
};

export function rexWebInvoke(module: string, member: string, args: Uint8Array) {
  assertReady();
  return wasmInvoke!(module, member, args);
}

export function decodeScalarsI32(bytes: Uint8Array) {
  return new Reader(bytes).readI32();
}

export function encodeScalarsI32(value: number) {
  const w = new Writer();
  w.writeI32(value);
  return w.toUint8Array();
}