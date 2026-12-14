const closures = new Map<number, (args: Uint8Array) => Uint8Array | Promise<Uint8Array>>();
let nextClosureId = 1;

export function rexWebRetainClosure(fn: (args: Uint8Array) => Uint8Array | Promise<Uint8Array>): number {
  const id = nextClosureId++;
  closures.set(id, fn);
  return id;
}

export function rexWebReleaseClosure(id: number) {
  closures.delete(id);
}

export function rexWebCallClosureSync(id: number, args: Uint8Array): Uint8Array {
  const fn = closures.get(id);
  if (!fn) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const out = fn(args);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`web closure ${id} is async`), { code: "ERR_REX_WEB_CLOSURE_ASYNC" });
  }
  return out;
}

export async function rexWebCallClosure(id: number, args: Uint8Array): Promise<Uint8Array> {
  const fn = closures.get(id);
  if (!fn) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const out = fn(args);
  return out instanceof Promise ? out : out;
}

export function rexWebEncodeClosure(fn: (args: Uint8Array) => Uint8Array | Promise<Uint8Array>, w: import("./codec.ts").Writer) {
  const id = rexWebRetainClosure(fn);
  w.writeI32(id);
}

/** Test hook: live closure registrations in the web host. */
export function rexWebClosureTableSize() {
  return closures.size;
}