type ListenerEntry = { listener: (payload: unknown) => void; active: boolean };

const listeners = new Map<string, ListenerEntry[]>();
const rustObservers = new Map<string, number>();

function key(module: string, event: string) {
  return `${module}\0${event}`;
}

function listFor(module: string, event: string) {
  const k = key(module, event);
  let list = listeners.get(k);
  if (!list) {
    list = [];
    listeners.set(k, list);
  }
  return list;
}

export type ObservedHook = (module: string, event: string, start: boolean) => void;

let observedHook: ObservedHook | null = null;
let deliverRustEvent: ((module: string, event: string, payload: unknown) => void) | null = null;

export function configureWebEvents(
  hook: ObservedHook | null,
  rustDeliver: ((module: string, event: string, payload: unknown) => void) | null = null,
) {
  observedHook = hook;
  deliverRustEvent = rustDeliver;
}

export function rexcWebDeliverEvent(module: string, event: string, payload: unknown) {
  deliverRustEvent?.(module, event, payload);
  const k = key(module, event);
  const entries = listeners.get(k);
  if (!entries?.length) return;
  for (const entry of entries) {
    if (!entry.active) continue;
    try {
      entry.listener(payload);
    } catch (error) {
      queueMicrotask(() => {
        throw error;
      });
    }
  }
}

export function rexcWebRustObserver(module: string, event: string, delta: number) {
  const k = key(module, event);
  const next = (rustObservers.get(k) ?? 0) + delta;
  if (next <= 0) {
    rustObservers.delete(k);
    observedHook?.(module, event, false);
    return;
  }
  rustObservers.set(k, next);
  if (next === delta && delta > 0) {
    observedHook?.(module, event, true);
  }
}

export function rexcWebAddListener(
  module: string,
  event: string,
  listener: (payload: unknown) => void,
): { remove(): void } {
  if (typeof listener !== "function") {
    throw new TypeError("rexc web: a listener must be a function");
  }
  const entry: ListenerEntry = { listener, active: true };
  const current = listFor(module, event);
  current.push(entry);
  if (current.length === 1) {
    observedHook?.(module, event, true);
  }
  return {
    remove() {
      if (!entry.active) return;
      entry.active = false;
      const k = key(module, event);
      const remaining = (listeners.get(k) ?? []).filter((e) => e !== entry);
      if (remaining.length > 0) {
        listeners.set(k, remaining);
        return;
      }
      listeners.delete(k);
      if ((rustObservers.get(k) ?? 0) === 0) {
        observedHook?.(module, event, false);
      }
    },
  };
}