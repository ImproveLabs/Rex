// `rex autolinking verify`: what would make an app's link wrong, found before a build.
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { linkCrate } from "./link.ts";
import { LinkError } from "./linked.ts";
import { APP_LINK_RLIB } from "./link-mode.ts";
import {
  findEnclosingWorkspace,
  hasRexRegistryConfig,
  isWorkspaceMember,
  readRootPatchRex,
  requiredRexPatchesFromLinkManifest,
  workspaceMemberPath,
} from "./workspace.ts";
import semver from "semver";
import { codegenTargetDir, findCodegen } from "./codegen.ts";
import { codegenCrates } from "./codegen-crates.ts";
import { readJson } from "./config.ts";
import { readCrate, REX_REGISTRY, type ResolvedCrate } from "./crate.ts";
import { PACKAGE_NAME, realpath } from "./paths.ts";
import type { Resolution } from "./resolve.ts";

export interface Problem {
  where: string;
  message: string;
}

export function verify(resolution: Resolution): Problem[] {
  const problems: Problem[] = [];
  const at = (path: string) => relative(resolution.projectRoot, path) || ".";
  for (const duplicate of resolution.duplicates) {
    problems.push({
      where: duplicate.name,
      message: `installed more than once (${duplicate.roots.map(at).join(", ")}); the app links the first. Dedupe it.`,
    });
  }
  const checkCrate = (crate: ResolvedCrate, own: boolean) => {
    if (crate.rex && crate.rex.registry !== REX_REGISTRY && !crate.rex.path?.startsWith(resolution.rex.crates)) {
      problems.push({
        where: at(join(crate.dir, "Cargo.toml")),
        message: `depends on rex other than from the rex registry: write rex = { version = "*", registry = "${REX_REGISTRY}" }`,
      });
    }
    if (own && crate.rex?.registry === REX_REGISTRY && !hasCargoConfig(crate.dir)) {
      problems.push({
        where: at(crate.dir),
        message: "names the rex registry but no .cargo/config.toml above it defines it (rex new writes one)",
      });
    }
  };
  for (const module of resolution.modules) {
    if (module.crate) checkCrate(module.crate, module.local);
    const pkg = existsSync(join(module.root, "package.json"))
      ? (readJson(join(module.root, "package.json")) as { peerDependencies?: Record<string, string> })
      : {};
    const range = pkg.peerDependencies?.[PACKAGE_NAME];
    if (range && !semver.satisfies(resolution.rex.version, range, { includePrerelease: true })) {
      problems.push({
        where: module.name,
        message: `needs ${PACKAGE_NAME}@${range}, but the app has ${resolution.rex.version}`,
      });
    }
    if (module.android && !existsSync(module.android.project)) {
      problems.push({ where: module.name, message: `no Android project at ${at(module.android.project)}` });
    }
    if (module.apple && !existsSync(module.apple.podspec)) {
      problems.push({ where: module.name, message: `no podspec at ${at(module.apple.podspec)}` });
    }
  }
  for (const crate of resolution.appCrates) checkCrate(crate, true);
  problems.push(...verifyLinkCrate(resolution));

  if (resolution.ownerCrate) {
    const owner = resolution.ownerCrate;
    checkCrate(owner, true);
    if (owner.services.length > 0 || owner.providers.length > 0 || owner.starts.length > 0) {
      problems.push({
        where: at(join(owner.dir, "Cargo.toml")),
        message:
          "the owner crate declares services, providers or start hooks, which the link crate cannot name since the owner depends on it: move them to a crate in link.crates",
      });
    }
    const linkDir = resolve(resolution.projectRoot, resolution.config.link.dir);
    if (!crateTypesInclude(owner, "cdylib") && !crateTypesInclude(owner, "staticlib")) {
      problems.push({
        where: at(join(owner.dir, "Cargo.toml")),
        message: 'the owner crate must set [lib] crate-type to include "cdylib" (Android) and/or "staticlib" (Apple)',
      });
    }
    const manifest = readFileSync(join(owner.dir, "Cargo.toml"), "utf8");
    const linkDep = relative(owner.dir, linkDir).replaceAll("\\", "/");
    if (!manifest.includes(linkDep) && !manifest.includes("rex-autolink") && !manifest.includes(APP_LINK_RLIB)) {
      problems.push({
        where: at(join(owner.dir, "Cargo.toml")),
        message: `add a path dependency on the generated link crate at ${at(linkDir)}`,
      });
    }
    const libRs = join(owner.dir, "src", "lib.rs");
    if (existsSync(libRs)) {
      const src = readFileSync(libRs, "utf8");
      if (!src.includes("::start()") && !src.includes("rex_link_start")) {
        problems.push({
          where: at(libRs),
          message: `call ${APP_LINK_RLIB}::start() (or export rex_link_start that does) from the app native entry point`,
        });
      }
    } else {
      problems.push({ where: at(owner.dir), message: "owner crate has no src/lib.rs" });
    }
    problems.push(...verifyEnclosingWorkspace(resolution));
  }

  for (const extra of resolution.androidExtraLibraries) {
    const crate = readCrate(extra.dir);
    if (!crateTypesInclude(crate, "cdylib")) {
      problems.push({
        where: at(join(crate.dir, "Cargo.toml")),
        message: `extra native library ${extra.lib} must be a cdylib crate`,
      });
    }
    checkCrate(crate, false);
  }

  return problems;
}

/**
 * The link crate as `rex` would write it: its services must each have one provider (`REX0504`, `REX0505`,
 * `REX0506`), and the committed copy must be the same, or a stale one could hide a missing provider. A link crate not
 * written yet is not checked: the build writes it.
 */
function verifyLinkCrate(resolution: Resolution): Problem[] {
  let link: ReturnType<typeof linkCrate>;
  try {
    link = linkCrate(resolution);
  } catch (error) {
    if (error instanceof LinkError) return [{ where: "link crate", message: error.message }];
    throw error;
  }
  if (!existsSync(join(link.dir, "Cargo.toml"))) return [];
  const stale = Object.entries(link.files)
    .filter(([file, contents]) => !existsSync(join(link.dir, file)) || readFileSync(join(link.dir, file), "utf8") !== contents)
    .map(([file]) => relative(resolution.projectRoot, join(link.dir, file)));
  return stale.length === 0
    ? []
    : [{
        where: relative(resolution.projectRoot, link.dir) || ".",
        message: `differs from what rex writes (${stale.join(", ")}): run rex autolinking link and commit the result`,
      }];
}

function crateTypesInclude(crate: ResolvedCrate, kind: string): boolean {
  if (crate.crateTypes.length === 0) return kind === "cdylib";
  return crate.crateTypes.includes(kind);
}

/** `rex check` warnings: Kotlin/Swift platform halves with no `web=` attribute. */
export function verifyWebWarnings(manifestPath: string): string[] {
  const rexJsonPath = join(dirname(manifestPath), "generated/rex.json");
  if (!existsSync(rexJsonPath)) return [];
  const manifest = readJson(rexJsonPath) as {
    modules?: { name: string; kotlin?: string; swift?: string; web?: string }[];
  };
  const warnings: string[] = [];
  for (const module of manifest.modules ?? []) {
    const native = Boolean(module.kotlin || module.swift);
    if (native && !module.web) {
      warnings.push(
        `module ${module.name} has a native platform half but no web= implementation (members will throw ERR_REX_UNSUPPORTED_PLATFORM on web unless pure Rust)`,
      );
    }
  }
  return warnings;
}

export function verifyCodegen(resolution: Resolution, binary = findCodegen(resolution.rex, codegenTargetDir(resolution.rex, resolution.projectRoot))): Problem[] {
  const problems: Problem[] = [];
  const at = (path: string) => relative(resolution.projectRoot, path) || ".";
  const named = [...resolution.modules.flatMap((m) => m.crate ?? []), ...resolution.appCrates].map((crate) => ({
    dir: crate.dir,
    manifest: join(crate.dir, "Cargo.toml"),
    discovered: false,
  }));
  const seen = new Set(named.map((crate) => realpath(crate.dir)));
  const discovered = codegenCrates(resolution).filter((crate) => crate.discovered && !seen.has(crate.dir));
  for (const crate of [...named, ...discovered]) {
    const args = ["check", "--manifest-path", crate.manifest, ...(crate.discovered ? ["--declared-only"] : [])];
    const result = spawnSync(binary, args, {
      cwd: crate.dir,
      encoding: "utf8",
    });
    if (result.error) {
      problems.push({ where: at(crate.dir), message: result.error.message });
    } else if (result.status !== 0) {
      const detail = `${result.stderr ?? ""}${result.stdout ?? ""}`.trim();
      problems.push({ where: at(crate.dir), message: detail || `rex-codegen check exited ${result.status}` });
    }
  }
  return problems;
}

function hasCargoConfig(dir: string): boolean {
  for (let current = resolve(dir); ; current = dirname(current)) {
    if (existsSync(join(current, ".cargo", "config.toml"))) return true;
    if (dirname(current) === current) return false;
  }
}

function verifyEnclosingWorkspace(resolution: Resolution): Problem[] {
  const owner = resolution.ownerCrate;
  if (!owner) return [];
  const workspace = findEnclosingWorkspace(owner);
  if (!workspace) return [];

  const problems: Problem[] = [];
  const at = (path: string) => relative(resolution.projectRoot, path) || ".";
  const linkDir = resolve(resolution.projectRoot, resolution.config.link.dir);
  const linkManifest = join(linkDir, "Cargo.toml");

  if (!isWorkspaceMember(workspace, linkManifest)) {
    const member = workspaceMemberPath(workspace, resolution.projectRoot, resolution.config.link.dir);
    problems.push({
      where: at(workspace.rootManifest),
      message: `add "${member}" to [workspace] members (required when link.owner is in this workspace; rex explain REX0502)`,
    });
  }

  const link = linkCrate(resolution);
  const linkToml = link.files["Cargo.toml"];
  if (linkToml) {
    const need = requiredRexPatchesFromLinkManifest(linkToml, linkDir, workspace.rootDir);
    const have = readRootPatchRex(workspace.rootManifest);
    const missing = Object.keys(need)
      .filter((name) => {
        const expected = need[name]!;
        const actual = have[name]?.path?.replaceAll("\\", "/");
        return actual !== expected;
      })
      .sort();
    if (missing.length > 0) {
      const lines = missing.map((name) => `${name} = { path = "${need[name]}" }`).join("\n");
      problems.push({
        where: at(workspace.rootManifest),
        message: `add [patch.rex] entries:\n${lines}\n(rex explain REX0502)`,
      });
    }
  }

  if (!hasRexRegistryConfig(workspace.rootDir)) {
    problems.push({
      where: at(join(workspace.rootDir, ".cargo", "config.toml")),
      message: `add a .cargo/config.toml at the workspace root with the rex registry (run rex autolinking link and copy from ${at(linkDir)}/.cargo/config.toml, or rex explain REX0502)`,
    });
  }

  return problems;
}
