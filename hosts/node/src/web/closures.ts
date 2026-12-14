const closures = new Map<number, (args: unknown) => unknown>();
let nextClosureId = 1;

export function rexWebRetainClosure(fn: (args: unknown) => unknown): number {
  const id = nextClosureId++;
  closures.set(id, fn);
  return id;
}

export function rexWebReleaseClosure(id: number) {
  closures.delete(id);
}

export function rexWebCallClosure(id: number, args: unknown): unknown {
  const fn = closures.get(id);
  if (!fn) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const packed = Array.isArray(args) ? args : [args];
  const out = fn(packed.length === 1 ? packed[0] : packed);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`web closure ${id} is async`), { code: "ERR_REX_WEB_CLOSURE_ASYNC" });
  }
  return out;
}

export async function rexWebCallClosureAsync(id: number, args: unknown): Promise<unknown> {
  const fn = closures.get(id);
  if (!fn) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const packed = Array.isArray(args) ? args : [args];
  const out = fn(packed.length === 1 ? packed[0] : packed);
  return out instanceof Promise ? out : out;
}

/** Test hook: live closure registrations in the web host. */
export function rexWebClosureTableSize() {
  return closures.size;
}