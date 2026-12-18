// A module's or app's Rust crate, as autolinking needs it: read from Cargo.toml with smol-toml and from the
// generated rex.json manifest.
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { parse } from "smol-toml";
import { type Cfg, eitherCfg, targetCfg } from "./cfg.ts";
import { ConfigError, readJson, type LinkPlatform } from "./config.ts";

/** Rex's crates, by their crates.io names, which are also their folders under `crates/` (docs/AUTOLINKING.md, "How a
 * module crate depends on Rex"). A module crate takes them by name (`rex = { package = "rexc", version = "*" }`), and
 * the app's workspace root patches each name to the crate of the Rex it installed. */
export const REX_CRATES = ["rexc", "rexc-macros", "rexc-buffer", "rexc-decl", "rexc-codegen"] as const;
export type RexCrate = (typeof REX_CRATES)[number];
/** The runtime crate's package name; code names it `rex`. */
export const REX_PACKAGE = "rexc";
export const isRexCrate = (name: string): name is RexCrate => (REX_CRATES as readonly string[]).includes(name);

export interface RexDependency {
  /** Taken by name from crates.io (no `path`, `git` or `registry`), which the app's workspace root patches. */
  named: boolean;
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
  /** How the crate depends on `rexc`, when it does. */
  rex?: RexDependency;
  /** The other crates it takes by name from crates.io: module crates it depends on, which the app patches to their
   * directories, among ordinary crates.io dependencies. */
  namedDependencies: string[];
  /** The directories of the crates it takes by path, its workspace's `{ workspace = true }` ones included: the crates
   * they take by name need patching too. */
  pathDependencies: string[];
  /** Pure Rust `#[rex::module] impl` types (registered as `REX_JS` and `REX_WEB`). */
  rustModules: string[];
  /** Every wasm buffer module, including `#[rex::object]` types (`REX_WEB` only). */
  rustWebModules: string[];
  /** For a `link.crates` entry that names its platforms, the link crates it joins; otherwise every one. */
  linkPlatforms?: LinkPlatform[];
  /** The Kotlin classes implementing its modules on Android (`kotlin` in rex.json). */
  kotlinModules: string[];
  /** The Swift classes implementing its modules on Apple (`swift` in rex.json). */
  swiftModules: string[];
  /** The crates linked into a library with it: its `[dependencies]` for any target, with an optional one only when a
   * default feature turns it on. Build and dev dependencies are not linked. `cfg` holds, by path or package name,
   * those only `[target.'cfg(…)'.dependencies]` tables name: the condition Cargo builds them under. */
  linked: { paths: string[]; named: string[]; cfg: Map<string, Cfg> };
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
  const dependencies: { group: Record<string, unknown>; cfg?: Cfg; normal: boolean }[] = [
    { group: table(toml.dependencies), normal: true },
    { group: table(toml["build-dependencies"]), normal: false },
  ];
  for (const [key, target] of Object.entries(table(toml.target))) {
    const cfg = targetCfg(key);
    dependencies.push({ group: table(table(target).dependencies), cfg, normal: true });
    dependencies.push({ group: table(table(target)["build-dependencies"]), cfg, normal: false });
  }
  const enabled = defaultEnabledDependencies(table(toml.features));
  const linked: ResolvedCrate["linked"] = { paths: [], named: [], cfg: new Map() };
  // Each linked dependency's condition, null when some table names it for every target.
  const conditions = new Map<string, Cfg | null>();
  const link = (list: string[], id: string, cfg: Cfg | undefined) => {
    if (!list.includes(id)) list.push(id);
    const known = conditions.get(id);
    conditions.set(id, known === null ? null : (known === undefined ? cfg : eitherCfg(known, cfg)) ?? null);
  };
  let rex: RexDependency | undefined;
  const namedDependencies: string[] = [];
  const pathDependencies: string[] = [];
  const workspace = enclosingWorkspaceDependencies(dir);
  const entries = dependencies.flatMap(({ group, cfg, normal }) => Object.entries(group).map(([key, value]) => ({ key, value, cfg, normal })));
  for (const { key, value, cfg, normal: isNormal } of entries) {
    let spec = typeof value === "string" ? { version: value } : table(value);
    let base = dir;
    if (spec.workspace === true && workspace) {
      const inherited = workspace.dependencies[key];
      spec = { ...(typeof inherited === "string" ? { version: inherited } : table(inherited)), ...spec };
      base = workspace.dir;
    }
    const name = typeof spec.package === "string" ? spec.package : key;
    const byName = typeof spec.path !== "string" && spec.git === undefined && spec.registry === undefined;
    if (isNormal && name !== REX_PACKAGE && (spec.optional !== true || enabled.has(key))) {
      if (byName) link(linked.named, name, cfg);
      if (typeof spec.path === "string") link(linked.paths, resolve(base, spec.path), cfg);
    }
    if (name === REX_PACKAGE) {
      rex = {
        named: byName,
        path: typeof spec.path === "string" ? resolve(dir, spec.path) : undefined,
        features: Array.isArray(spec.features) ? spec.features.filter((f): f is string => typeof f === "string") : [],
      };
    } else if (byName) {
      namedDependencies.push(name);
    } else if (typeof spec.path === "string") {
      pathDependencies.push(resolve(base, spec.path));
    }
  }
  for (const [id, cfg] of conditions) if (cfg !== null) linked.cfg.set(id, cfg);
  return {
    dir,
    crateTypes,
    package: pkg.name,
    lib: typeof libName === "string" ? libName : pkg.name.replaceAll("-", "_"),
    rex,
    namedDependencies,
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
