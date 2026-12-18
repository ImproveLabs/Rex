// Rust modules on Bun and Node: opens a link crate built with `rexc rust build --platform node` (the `node` feature of
// the `rexc` crate: rexc_js.h over Node-API) and installs its modules in `globalThis.expo.modules`, where every generated
// `<Module>.gen.ts` looks them up, as it does on Hermes. Runs unchanged on Bun and on Node.

import { realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** What the add-on's scope holds: pending calls, held listeners, live object wrappers, listener errors reported. */
export interface RexcRustStats {
  pending: number;
  listeners: number;
  objects: number;
  reports: number;
}

interface RustHost {
  stats(): RexcRustStats;
  onListenerError(reporter: ((error: unknown) => void) | undefined): void;
}

export interface RexcRustLibrary {
  /** The library file, resolved. */
  readonly path: string;
  /** The module objects by their JavaScript name, as Hermes sees them in `expo.modules`. */
  readonly modules: Readonly<Record<string, Record<string, unknown>>>;
  /** One module, typed by the generated declarations. Throws for a name the library lacks. */
  module<T = Record<string, unknown>>(name: string): T;
  stats(): RexcRustStats;
  /**
   * Receive exceptions thrown by JavaScript listeners that Rust calls. Without a reporter they are uncaught, as an
   * exception from an EventEmitter listener is. Pass undefined to remove it.
   */
  onListenerError(reporter: ((error: unknown) => void) | undefined): void;
}

export interface LoadRustOptions {
  /** Install the modules in `globalThis.expo.modules` for the generated `<Module>.gen.ts`. Default true. */
  global?: boolean;
}

type ExpoGlobal = { expo?: { modules?: Record<string, unknown> } };

const libraries = new Map<string, RexcRustLibrary>();

function toPath(location: string | URL): string {
  return location instanceof URL || location.startsWith("file:") ? fileURLToPath(location) : location;
}

/**
 * Open a Rexc link library built for Bun and Node and make its Rust modules callable. Import the generated
 * `<Module>.gen.ts` after this returns: it reads `globalThis.expo.modules` when it is evaluated.
 */
export function loadRexcRustLibrary(library: string | URL, options: LoadRustOptions = {}): RexcRustLibrary {
  let path = toPath(library);
  try {
    path = realpathSync(path);
  } catch {
    throw Object.assign(new Error(`rexc-node: no library at ${path}; build it with \`rexc rust build --platform node\``), {
      code: "ERR_REXC_NO_LIBRARY",
    });
  }
  const cached = libraries.get(path);
  if (cached) {
    if (options.global !== false) install(cached);
    return cached;
  }
  const addon = { exports: {} as Record<string, unknown> };
  process.dlopen(addon, path);
  const { __rexcHost, ...exported } = addon.exports;
  if (!__rexcHost) {
    throw Object.assign(new Error(`rexc-node: ${path} is not a Rexc Rust library (no __rexcHost export)`), {
      code: "ERR_REXC_NOT_RUST",
    });
  }
  const host = __rexcHost as RustHost;
  const modules = Object.freeze(exported as Record<string, Record<string, unknown>>);
  const loaded: RexcRustLibrary = {
    path,
    modules,
    module<T>(name: string): T {
      const found = modules[name];
      if (!found) throw Object.assign(new Error(`rexc-node: ${path} has no module ${name}`), { code: "ERR_REXC_NO_MODULE" });
      return found as T;
    },
    stats: () => host.stats(),
    onListenerError: (reporter) => host.onListenerError(reporter),
  };
  libraries.set(path, loaded);
  if (options.global !== false) install(loaded);
  return loaded;
}

/** Two libraries may not install modules of the same name. */
function install(library: RexcRustLibrary): void {
  const global = globalThis as ExpoGlobal;
  const expo = (global.expo ??= {});
  const modules = (expo.modules ??= {});
  for (const [name, module] of Object.entries(library.modules)) {
    const existing = modules[name];
    if (existing !== undefined && existing !== module) {
      throw Object.assign(new Error(`rexc-node: another library already installed the module ${name}`), {
        code: "ERR_REXC_DUPLICATE",
      });
    }
    modules[name] = module;
  }
}

/** A module of any Rust library loaded so far, for `requireRexcModule`. */
export function loadedRustModule(name: string): Record<string, unknown> | undefined {
  for (const library of libraries.values()) {
    if (Object.hasOwn(library.modules, name)) return library.modules[name];
  }
  return undefined;
}
