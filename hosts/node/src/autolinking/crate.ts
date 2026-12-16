// A module's or app's Rust crate, as autolinking needs it: read from Cargo.toml with smol-toml and from the
// generated rex.json manifest.
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { parse } from "smol-toml";
import { ConfigError, readJson } from "./config.ts";

/** The registry name module crates use for Rex's crates (docs/AUTOLINKING.md, "How a module crate depends on Rex"). */
export const REX_REGISTRY = "rex";
export const REX_CRATES = ["rex", "rex-macros", "rex-buffer", "rex-decl", "rex-codegen"] as const;

export interface RexDependency {
  /** `"rex"` for the registry form, `undefined` for a path or other dependency. */
  registry?: string;
  path?: string;
  features: string[];
}

export interface ResolvedCrate {
  dir: string;
  /** `[lib] crate-type` from Cargo.toml when present. */
  crateTypes: string[];
  /** The package name (`[package] name`), the dependency key in the link crate. */
  package: string;
  /** The library name (`[lib] name`, else the package name with `-` as `_`), the name in Rust paths. */
  lib: string;
  /** How the crate depends on `rex`, when it does. */
  rex?: RexDependency;
  /** Other crates it takes from the `rex` registry (module crates it depends on). */
  registryDependencies: string[];
  /** The directories of the crates it takes by path, its workspace's `{ workspace = true }` ones included: their
   * own `rex` registry dependencies need patching too. */
  pathDependencies: string[];
  /** Pure Rust `#[rex::module] impl` types (registered as `REX_JS` and `REX_WEB`). */
  rustModules: string[];
  /** Every wasm buffer module, including `#[rex::object]` types (`REX_WEB` only). */
  rustWebModules: string[];
  /** The Kotlin classes implementing its modules on Android (`kotlin` in rex.json). */
  kotlinModules: string[];
  /** The Swift classes implementing its modules on Apple (`swift` in rex.json). */
  swiftModules: string[];
  /** The crates linked into a library with it: its `[dependencies]` for any target, with an optional one only when a
   * default feature turns it on. Build and dev dependencies are not linked. */
  linked: { paths: string[]; registry: string[] };
  /** Its `#[rex::service]` traits (`services` in rex.json, SERVICES.md 3.2). */
  services: ManifestService[];
  /** Its `#[rex::provide]` impls (`providers` in rex.json). */
  providers: ManifestProvider[];
  /** Its `#[rex::start]` functions, in source order (`starts` in rex.json). */
  starts: ManifestStart[];
}

/** A platform as rex.json names it: Rex's backends. */
export type LinkedPlatform = "android" | "apple" | "web";

export interface ManifestService {
  name: string;
  optional: boolean;
  platforms: LinkedPlatform[];
  source: string;
}

export interface ManifestProvider {
  /** The provider's type, public at its crate's root. */
  type: string;
  /** The service trait as `<crate>::<Trait>`, the crate as the provider's crate imports it, or `crate` for its own. */
  service: string;
  platforms: LinkedPlatform[];
  source: string;
}

export interface ManifestStart {
  name: string;
  /** Skipped when the process has no host (`#[rex::start(host)]`). */
  host: boolean;
  platforms: LinkedPlatform[];
  source: string;
}

type Table = Record<string, unknown>;
const table = (value: unknown): Table => (value && typeof value === "object" ? (value as Table) : {});

const workspaceDependencies = new Map<string, { dir: string; dependencies: Table } | undefined>();

/** The `[workspace.dependencies]` of the Cargo workspace whose root manifest is `dir` or the nearest above it. */
function enclosingWorkspaceDependencies(dir: string): { dir: string; dependencies: Table } | undefined {
  for (let current = resolve(dir); ; ) {
    const manifest = join(current, "Cargo.toml");
    if (existsSync(manifest)) {
      const text = readFileSync(manifest, "utf8");
      if (/^\[workspace(?:\.|\])/m.test(text)) {
        if (!workspaceDependencies.has(manifest)) {
          let dependencies: Table | undefined;
          try {
            dependencies = table(table((parse(text) as Table).workspace).dependencies);
          } catch {
            dependencies = undefined;
          }
          workspaceDependencies.set(manifest, dependencies && { dir: current, dependencies });
        }
        return workspaceDependencies.get(manifest);
      }
    }
    const parent = dirname(current);
    if (parent === current) return undefined;
    current = parent;
  }
}

export function readCrate(dir: string): ResolvedCrate {
  const manifest = join(dir, "Cargo.toml");
  if (!existsSync(manifest)) throw new ConfigError(`${manifest}: no Cargo.toml`);
  let toml: Table;
  try {
    toml = parse(readFileSync(manifest, "utf8")) as Table;
  } catch (error) {
    throw new ConfigError(`${manifest}: ${(error as Error).message}`);
  }
  const pkg = table(toml.package);
  if (typeof pkg.name !== "string") throw new ConfigError(`${manifest}: no [package] name`);
  const libTable = table(toml.lib);
  const libName = libTable.name;
  const crateType = libTable["crate-type"];
  const crateTypes = Array.isArray(crateType)
    ? crateType.filter((t): t is string => typeof t === "string")
    : typeof crateType === "string"
      ? [crateType]
      : [];
  const normal = [table(toml.dependencies)];
  const build = [table(toml["build-dependencies"])];
  for (const target of Object.values(table(toml.target))) {
    normal.push(table(table(target).dependencies));
    build.push(table(table(target)["build-dependencies"]));
  }
  const dependencies = [...normal.map((group) => ({ group, normal: true })), ...build.map((group) => ({ group, normal: false }))];
  const enabled = defaultEnabledDependencies(table(toml.features));
  const linked: ResolvedCrate["linked"] = { paths: [], registry: [] };
  let rex: RexDependency | undefined;
  const registryDependencies: string[] = [];
  const pathDependencies: string[] = [];
  const workspace = enclosingWorkspaceDependencies(dir);
  const entries = dependencies.flatMap(({ group, normal }) => Object.entries(group).map(([key, value]) => ({ key, value, normal })));
  for (const { key, value, normal: isNormal } of entries) {
    let spec = typeof value === "string" ? { version: value } : table(value);
    let base = dir;
    if (spec.workspace === true && workspace) {
      const inherited = workspace.dependencies[key];
      spec = { ...(typeof inherited === "string" ? { version: inherited } : table(inherited)), ...spec };
      base = workspace.dir;
    }
    const name = typeof spec.package === "string" ? spec.package : key;
    const registry = typeof spec.registry === "string" ? spec.registry : undefined;
    if (isNormal && name !== "rex" && (spec.optional !== true || enabled.has(key))) {
      if (registry === REX_REGISTRY && !linked.registry.includes(name)) linked.registry.push(name);
      const path = typeof spec.path === "string" ? resolve(base, spec.path) : undefined;
      if (registry !== REX_REGISTRY && path && !linked.paths.includes(path)) linked.paths.push(path);
    }
    if (name === "rex") {
      rex = {
        registry,
        path: typeof spec.path === "string" ? resolve(dir, spec.path) : undefined,
        features: Array.isArray(spec.features) ? spec.features.filter((f): f is string => typeof f === "string") : [],
      };
    } else if (registry === REX_REGISTRY) {
      registryDependencies.push(name);
    } else if (typeof spec.path === "string") {
      pathDependencies.push(resolve(base, spec.path));
    }
  }
  return {
    dir,
    crateTypes,
    package: pkg.name,
    lib: typeof libName === "string" ? libName : pkg.name.replaceAll("-", "_"),
    rex,
    registryDependencies,
    pathDependencies,
    linked,
    ...manifestModules(dir),
  };
}

/** The optional dependencies the `default` feature turns on, directly or through other features. */
function defaultEnabledDependencies(features: Table): Set<string> {
  const enabled = new Set<string>();
  const seen = new Set<string>();
  const visit = (feature: string) => {
    if (seen.has(feature)) return;
    seen.add(feature);
    const entries = features[feature];
    if (!Array.isArray(entries)) {
      // A feature that is not declared is an optional dependency's implicit feature.
      if (feature !== "default") enabled.add(feature);
      return;
    }
    for (const entry of entries) {
      if (typeof entry !== "string") continue;
      if (entry.startsWith("dep:")) enabled.add(entry.slice(4));
      else if (entry.includes("/")) {
        const [dependency] = entry.split("/");
        // `name?/feature` only adds a feature when something else turns the dependency on.
        if (dependency && !dependency.endsWith("?")) enabled.add(dependency);
      } else visit(entry);
    }
  };
  visit("default");
  return enabled;
}

interface ManifestModule {
  name: string;
  implementation?: string;
  kotlin?: string;
  swift?: string;
  platforms?: string[];
}

function manifestModules(
  dir: string,
): Pick<
  ResolvedCrate,
  "rustModules" | "rustWebModules" | "kotlinModules" | "swiftModules" | "services" | "providers" | "starts"
> {
  const path = join(dir, "generated", "rex.json");
  const manifest = existsSync(path)
    ? (readJson(path) as {
        modules?: ManifestModule[];
        objects?: { name: string }[];
        services?: ManifestService[];
        providers?: ManifestProvider[];
        starts?: ManifestStart[];
      })
    : {};
  const modules = manifest.modules ?? [];
  const objects = manifest.objects ?? [];
  const on = (m: ManifestModule, platform: string) => m.implementation !== "rust" && (m.platforms ?? []).includes(platform);
  const rustModules = modules.filter((m) => m.implementation === "rust").map((m) => m.name);
  return {
    rustModules,
    rustWebModules: [...rustModules, ...objects.map((object) => object.name)],
    kotlinModules: modules.flatMap((m) => (on(m, "android") && m.kotlin ? [m.kotlin] : [])),
    swiftModules: modules.flatMap((m) => (on(m, "apple") && m.swift ? [m.swift] : [])),
    services: manifest.services ?? [],
    providers: manifest.providers ?? [],
    starts: manifest.starts ?? [],
  };
}
