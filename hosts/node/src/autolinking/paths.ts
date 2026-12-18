// Where the parts of Rexc are: in the published package, or in a Rexc checkout (hosts/node inside the repository).
import { existsSync, readFileSync, realpathSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const PACKAGE_NAME = "@improvelabs/rexc";

export interface RexcPaths {
  /** The package root (the directory of its package.json). */
  root: string;
  version: string;
  /** `true` in a Rexc checkout, where the crates and Apple sources are outside the package. */
  checkout: boolean;
  /** The directory holding the crates (`rexc`, `rexc-macros`, ..., `rexc-codegen`). */
  crates: string;
  /** The CLI entry point, run with Node (or Bun). */
  cli: string;
  android: { autolinking: string; link: string; maven: string };
  apple: { dir: string; core: string; macros: string; modulemap: string };
  templates: string;
}

function packageRootFrom(start: string): string {
  for (let dir = start; ; dir = dirname(dir)) {
    const manifest = join(dir, "package.json");
    if (existsSync(manifest) && (JSON.parse(readFileSync(manifest, "utf8")) as { name?: string }).name === PACKAGE_NAME) {
      return dir;
    }
    if (dirname(dir) === dir) throw new Error(`no ${PACKAGE_NAME} package above ${start}`);
  }
}

/** The paths of the Rexc package at `root` (by default, the one this file belongs to). */
export function rexcPaths(root = packageRootFrom(dirname(fileURLToPath(import.meta.url)))): RexcPaths {
  const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8")) as {
    version: string;
    bin?: Record<string, string>;
  };
  const checkout = !existsSync(join(root, "crates", "rexc", "Cargo.toml"));
  const repo = resolve(root, "../..");
  const appleSources = checkout ? join(repo, "rexc-apple", "Sources") : join(root, "apple");
  const packagedMaven = join(root, "android", "maven");
  return {
    root,
    version: pkg.version,
    checkout,
    crates: checkout ? join(repo, "crates") : join(root, "crates"),
    cli: join(root, pkg.bin?.rexc ?? "bin/rexc.js"),
    android: {
      autolinking: join(root, "android", "autolinking"),
      link: join(root, "android", "link"),
      maven: checkout && !existsSync(packagedMaven) ? join(repo, "maven") : packagedMaven,
    },
    apple: {
      dir: join(root, "apple"),
      core: checkout ? join(repo, "rexc-apple") : join(root, "apple"),
      macros: checkout ? join(repo, "rexc-apple", ".build", "release", "RexcMacros") : join(root, "apple", "bin", "RexcMacros"),
      modulemap: join(appleSources, "RexcCoreC", "module.modulemap"),
    },
    templates: join(root, "templates"),
  };
}

/** The `@improvelabs/rexc` an app at `projectRoot` installed, else the one running. */
export function rexcPathsFor(projectRoot: string): RexcPaths {
  for (const dir of nodeModulePaths(projectRoot)) {
    const candidate = join(dir, PACKAGE_NAME);
    if (existsSync(join(candidate, "package.json"))) {
      const paths = rexcPaths(realpath(candidate));
      // Generated manifests name Rexc's crates through the app's node_modules, not the store path it resolves to, so
      // they stay the same across checkouts, worktrees with a linked node_modules, and Rexc versions.
      return paths.checkout ? paths : { ...paths, crates: join(candidate, "crates") };
    }
  }
  return rexcPaths();
}

/** Use the host's package search paths, including workspace and isolated installs. */
export function nodeModulePaths(dir: string): string[] {
  return createRequire(resolve(dir, "package.json")).resolve.paths(PACKAGE_NAME) ?? [];
}

export function realpath(path: string): string {
  return realpathSync.native(path);
}
