const closures = new Map<number, { fn: (args: unknown) => unknown; refs: number }>();
let nextClosureId = 1;

export function rexWebRetainClosure(fn: (args: unknown) => unknown): number {
  const id = nextClosureId++;
  closures.set(id, { fn, refs: 1 });
  return id;
}

export function rexWebAddRefClosure(id: number) {
  const entry = closures.get(id);
  if (!entry) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  entry.refs += 1;
}

export function rexWebReleaseClosure(id: number) {
  const entry = closures.get(id);
  if (!entry) return;
  entry.refs -= 1;
  if (entry.refs <= 0) closures.delete(id);
}

export function rexWebCallClosure(id: number, args: unknown): unknown {
  const entry = closures.get(id);
  if (!entry) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const packed = Array.isArray(args) ? args : [args];
  const out = entry.fn(packed.length === 1 ? packed[0] : packed);
  if (out instanceof Promise) {
    throw Object.assign(new Error(`web closure ${id} is async`), { code: "ERR_REX_WEB_CLOSURE_ASYNC" });
  }
  return out;
}

export async function rexWebCallClosureAsync(id: number, args: unknown): Promise<unknown> {
  const entry = closures.get(id);
  if (!entry) {
    throw Object.assign(new Error(`web closure ${id} is not registered`), { code: "ERR_REX_CLOSURE_DROPPED" });
  }
  const packed = Array.isArray(args) ? args : [args];
  const out = entry.fn(packed.length === 1 ? packed[0] : packed);
  return out instanceof Promise ? out : out;
}

/** Test hook: live closure registrations in the web host. */
export function rexWebClosureTableSize() {
  return closures.size;
}