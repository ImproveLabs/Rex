// The JavaScript half of Rexc's Node host: opens a Rexc module library as the Node-API add-on it is (a library that
// depends on RexcNodeAPI gets a Node half from @RexcModule, in the shape of Expo's `_decorateModule`), and gives each
// module the listener surface an Expo module has (`addListener` returning a subscription with `remove()`,
// `removeListener`, `removeAllListeners`, `listenerCount`, `emit`). The members (functions, async functions,
// getters) are defined by the library's generated Node half. Runs unchanged on Bun and on Node.

import { createRequire } from "node:module";
import { existsSync, readFileSync, realpathSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { moduleContract, nodeModules, readManifest, type MemberFingerprint, type ModuleContract } from "./manifest.ts";
import { loadedRustModule } from "./rust.ts";

export { loadRexcRustLibrary, type LoadRustOptions, type RexcRustLibrary, type RexcRustStats } from "./rust.ts";

/** What an async member accepts after its declared parameters. */
export interface RexcCallOptions {
  /** Aborting rejects the call at once with the signal's reason and cancels the Swift task. */
  signal?: AbortSignal;
}

/** What `addListener` returns, as in Expo. */
export interface RexcEventSubscription {
  remove(): void;
}

// biome-ignore lint: a map of event names to listener signatures, as Expo's `EventsMap`.
export type RexcEventsMap = Record<string, (...args: any[]) => void>;

/** The listener surface every Rexc module object has, typed by its events (Expo's `NativeModule<EventsMap>`). */
export interface RexcModule<Events extends RexcEventsMap = RexcEventsMap> {
  addListener<Name extends keyof Events & string>(eventName: Name, listener: Events[Name]): RexcEventSubscription;
  removeListener<Name extends keyof Events & string>(eventName: Name, listener: Events[Name]): void;
  removeAllListeners(eventName: keyof Events & string): void;
  listenerCount(eventName: keyof Events & string): number;
  emit<Name extends keyof Events & string>(eventName: Name, ...args: Parameters<Events[Name]>): void;
}

export interface RexcLibrary {
  /** The library file, resolved. */
  readonly path: string;
  /** The module objects by their JavaScript name. */
  readonly modules: Readonly<Record<string, RexcModule>>;
  /** One module, typed by the generated declarations. Throws for a name the library lacks. */
  module<T = RexcModule>(name: string): T;
}

export interface LoadOptions {
  /** The class contracts embedded by rexc-node-types. */
  classes?: Record<string, ModuleContract>;
  /** The manifest: a path, a file URL or the parsed object. Default: `rexc.json` beside the library. */
  manifest?: string | URL | object;
}

export interface HostStats {
  pending: number;
  subscriptions: number;
  alive: number;
  callsCompleted: number;
  eventsDelivered: number;
  sinks: number;
}

interface ModuleDescriptor {
  name: string;
  className: string;
  object: object;
  events: string[];
  fingerprints: MemberFingerprint[];
  subscribe(eventName: string, target: object): number;
}

/** What every library with a Node half has. */
interface NativeHost {
  init(dispatch: (target: object, eventName: string, ...payload: unknown[]) => void, onAbort: OnAbort): void;
  unsubscribe(id: number): void;
  stats(): HostStats;
  napiVersion: number;
}

/** A library with a Node half, opened as an add-on. */
interface NodeHalf extends NativeHost {
  module(className: string): ModuleDescriptor;
}

type OnAbort = (signal: AbortSignal, cancel: (reason: unknown) => void) => () => void;

function toPath(location: string | URL): string {
  return location instanceof URL || location.startsWith("file:") ? fileURLToPath(location) : location;
}

/** Every library with a Node half opened so far. */
const hosts = new Set<NativeHost>();

/** What the hosts hold, summed: pending calls, live Swift subscriptions, and whether they keep the event loop alive. */
export function hostStats(): HostStats {
  const total: HostStats = { pending: 0, subscriptions: 0, alive: 0, callsCompleted: 0, eventsDelivered: 0, sinks: 0 };
  for (const native of hosts) {
    const stats = native.stats();
    for (const key of Object.keys(total) as (keyof HostStats)[]) total[key] += stats[key];
  }
  return total;
}

const onAbort: OnAbort = (signal, cancel) => {
  const listener = () => cancel(signal.reason);
  signal.addEventListener("abort", listener, { once: true });
  return () => signal.removeEventListener("abort", listener);
};

// MARK: - Events

interface Entry {
  listener: (...args: unknown[]) => void;
  active: boolean;
}

interface ModuleState {
  descriptor: ModuleDescriptor;
  native: NativeHost;
  /** Replaced, never mutated, so a delivery in progress keeps its list. */
  listeners: Map<string, Entry[]>;
  subscriptions: Map<string, number>;
}

const states = new WeakMap<object, ModuleState>();

/** Called by the add-on on the JavaScript thread for each event Swift sent. */
function dispatch(target: object, eventName: string, ...payload: unknown[]): void {
  const entries = states.get(target)?.listeners.get(eventName);
  if (entries) deliver(entries, payload);
}

function deliver(entries: Entry[], payload: unknown[]): void {
  for (const entry of entries) {
    // A listener removed by an earlier one in this same delivery is not called.
    if (!entry.active) continue;
    try {
      entry.listener(...payload);
    } catch (error) {
      // Like an exception in a timer callback: reported as uncaught, without stopping the others.
      queueMicrotask(() => {
        throw error;
      });
    }
  }
}

function addListener(state: ModuleState, object: object, eventName: string, listener: (...args: unknown[]) => void): RexcEventSubscription {
  if (typeof listener !== "function") throw new TypeError("rexc-node: a listener must be a function");
  const entry: Entry = { listener, active: true };
  const current = state.listeners.get(eventName) ?? [];
  state.listeners.set(eventName, [...current, entry]);
  if (current.length === 0) {
    // The first listener: Rexc counts it and runs `didStartListening` on its 0 → 1.
    const id = state.descriptor.subscribe(eventName, object);
    if (id >= 0) state.subscriptions.set(eventName, id);
  }
  return { remove: () => removeEntry(state, eventName, entry) };
}

function removeEntry(state: ModuleState, eventName: string, entry: Entry): void {
  if (!entry.active) return;
  entry.active = false;
  const remaining = (state.listeners.get(eventName) ?? []).filter((e) => e !== entry);
  if (remaining.length > 0) {
    state.listeners.set(eventName, remaining);
    return;
  }
  state.listeners.delete(eventName);
  const id = state.subscriptions.get(eventName);
  if (id !== undefined) {
    state.subscriptions.delete(eventName);
    state.native.unsubscribe(id);
  }
}

function decorate(descriptor: ModuleDescriptor, native: NativeHost): RexcModule {
  const object = descriptor.object;
  const state: ModuleState = { descriptor, native, listeners: new Map(), subscriptions: new Map() };
  states.set(object, state);
  const methods = {
    addListener: (eventName: string, listener: (...args: unknown[]) => void) => addListener(state, object, eventName, listener),
    removeListener: (eventName: string, listener: (...args: unknown[]) => void) => {
      const entry = state.listeners.get(eventName)?.find((e) => e.listener === listener && e.active);
      if (entry) removeEntry(state, eventName, entry);
    },
    removeAllListeners: (eventName: string) => {
      for (const entry of state.listeners.get(eventName) ?? []) removeEntry(state, eventName, entry);
    },
    listenerCount: (eventName: string) => state.listeners.get(eventName)?.length ?? 0,
    emit: (eventName: string, ...args: unknown[]) => {
      const entries = state.listeners.get(eventName);
      if (entries) deliver(entries, args);
    },
  };
  for (const [name, value] of Object.entries(methods)) {
    // Expo's module object is an EventEmitter, so these names are taken; a member by the same name would
    // be lost (the native object makes its members unconfigurable), so say which.
    if (Object.hasOwn(object, name)) {
      throw Object.assign(new TypeError(`Rexc module '${descriptor.name}': its member '${name}' has the name of an EventEmitter method; rename it in the Rust declaration`), { code: "ERR_REXC_RESERVED_NAME" });
    }
    Object.defineProperty(object, name, { value, enumerable: false, writable: false, configurable: false });
  }
  Object.defineProperty(object, Symbol.toStringTag, { value: `RexcModule ${descriptor.name}` });
  return object as RexcModule;
}

// MARK: - Libraries

const libraries = new Map<string, RexcLibrary>();

function manifestOf(library: string, manifest: LoadOptions["manifest"]): unknown {
  if (manifest !== undefined && typeof manifest === "object" && !(manifest instanceof URL)) return manifest;
  const path = manifest === undefined ? join(dirname(library), "rexc.json") : toPath(manifest);
  let source: string;
  try {
    source = readFileSync(path, "utf8");
  } catch (error) {
    throw Object.assign(new Error(`rexc-node: can't read the Rexc manifest ${path}: ${(error as Error).message}`), { code: "ERR_REXC_NO_MANIFEST" });
  }
  return JSON.parse(source);
}

/**
 * Loads a Rexc module library and returns its modules. The manifest is checked against the library
 * (Rexc's drift check names the member that changed). Loading the same file again returns the same
 * modules. Libraries are never unloaded.
 */
export function loadRexcLibrary(library: string | URL, options: LoadOptions = {}): RexcLibrary {
  let path = toPath(library);
  try {
    path = realpathSync(path);
  } catch {
    // openNodeHalf reports a missing file with its own code.
  }
  const cached = libraries.get(path);
  if (cached) return cached;
  const modules: Record<string, RexcModule> = Object.create(null);
  const native = openNodeHalf(path);
  const classes = options.classes ?? Object.fromEntries(
    nodeModules(readManifest(manifestOf(path, options.manifest))).map((module) => [module.swift, moduleContract(module)]),
  );
  const descriptors = Object.entries(classes).map(([className, contract]) => {
    const descriptor = native.module(className);
    checkContract(contract, descriptor);
    return descriptor;
  });
  for (const descriptor of descriptors) modules[descriptor.name] = decorate(descriptor, native);
  const loaded: RexcLibrary = {
    path,
    modules: Object.freeze(modules),
    module<T>(name: string): T {
      const found = modules[name];
      if (!found) throw Object.assign(new Error(`rexc-node: ${path} has no module ${name}`), { code: "ERR_REXC_NO_MODULE" });
      return found as T;
    },
  };
  libraries.set(path, loaded);
  return loaded;
}

function checkContract(expected: ModuleContract, actual: ModuleDescriptor): void {
  const drift = (message: string) => Object.assign(
    new Error(`Rexc module '${expected.name}': ${message}; regenerate the manifest and rebuild the library`),
    { code: "ERR_REXC_DRIFT" },
  );
  if (expected.name !== actual.name) throw drift(`the library exports it as '${actual.name}'`);
  const members = new Map(actual.fingerprints.map(([name, kind, fingerprint]) => [name, { kind, fingerprint }]));
  for (const [name, kind, fingerprint] of expected.fingerprints) {
    const member = members.get(name);
    if (!member) throw drift(`the Swift module has no member '${name}'`);
    if (member.kind !== kind || member.fingerprint !== fingerprint) {
      throw drift(`the Swift member '${name}' differs from the manifest`);
    }
    members.delete(name);
  }
  const extra = members.keys().next();
  if (!extra.done) throw drift(`the Swift module has a member '${extra.value}' that the manifest lacks`);
}

/** Opens a library with a Node half as the add-on it is (any file name: `process.dlopen`, not `require`). */
function openNodeHalf(path: string): NodeHalf {
  if (!existsSync(path)) {
    throw Object.assign(new Error(`rexc-node: no library at ${path}`), { code: "ERR_REXC_LIBRARY_NOT_FOUND" });
  }
  const holder = { exports: {} as NodeHalf };
  process.dlopen(holder, path);
  const native = holder.exports;
  if (typeof native.module !== "function") {
    throw Object.assign(new Error(`rexc-node: ${path} has no Node half (build it with RexcNodeAPI and import RexcNodeAPI in its module files)`), {
      code: "ERR_REXC_NO_NODE_HALF",
    });
  }
  if (!hosts.has(native)) {
    native.init(dispatch, onAbort);
    hosts.add(native);
  }
  return native;
}

/** A module of any library loaded so far, Swift or Rust, by name, as Expo's `requireNativeModule`. */
export function requireRexcModule<T = RexcModule>(name: string): T {
  for (const library of libraries.values()) {
    if (name in library.modules) return library.modules[name] as T;
  }
  const rust = loadedRustModule(name);
  if (rust) return rust as T;
  throw Object.assign(new Error(`rexc-node: no loaded Rexc library has a module ${name}`), { code: "ERR_REXC_NO_MODULE" });
}

/**
 * The root of the package that contains `from` (a file URL, such as `import.meta.url`): the nearest
 * directory with a package.json. For generated loaders, which work from source and from a bundle.
 */
export function packageRoot(from: string | URL): string {
  let directory = dirname(toPath(from));
  for (;;) {
    if (existsSync(join(directory, "package.json"))) return directory;
    const parent = dirname(directory);
    if (parent === directory) throw new Error(`rexc-node: no package.json above ${toPath(from)}`);
    directory = parent;
  }
}
