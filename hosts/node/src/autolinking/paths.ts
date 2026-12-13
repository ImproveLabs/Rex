// Where the parts of Rex are: in the published package, or in a Rex checkout (hosts/node inside the repository).
import { existsSync, readFileSync, realpathSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const PACKAGE_NAME = "@improvelabs/rex";

export interface RexPaths {
  /** The package root (the directory of its package.json). */
  root: string;
  version: string;
  /** `true` in a Rex checkout, where the crates and Apple sources are outside the package. */
  checkout: boolean;
  /** The directory holding the crates (`rex`, `rex-macros`, ..., `rex-codegen`). */
  rust: string;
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

/** The paths of the Rex package at `root` (by default, the one this file belongs to). */
export function rexPaths(root = packageRootFrom(dirname(fileURLToPath(import.meta.url)))): RexPaths {
  const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8")) as {
    version: string;
    bin?: Record<string, string>;
  };
  const checkout = !existsSync(join(root, "rust", "rex", "Cargo.toml"));
  const repo = resolve(root, "../..");
  const appleSources = checkout ? join(repo, "rex-apple", "Sources") : join(root, "apple");
  const packagedMaven = join(root, "android", "maven");
  return {
    root,
    version: pkg.version,
    checkout,
    rust: checkout ? join(repo, "rust") : join(root, "rust"),
    cli: join(root, pkg.bin?.rex ?? "bin/rex.js"),
    android: {
      autolinking: join(root, "android", "autolinking"),
      link: join(root, "android", "link"),
      maven: checkout && !existsSync(packagedMaven) ? join(repo, "maven") : packagedMaven,
    },
    apple: {
      dir: join(root, "apple"),
      core: checkout ? join(repo, "rex-apple") : join(root, "apple"),
      macros: checkout ? join(repo, "rex-apple", ".build", "release", "RexMacros") : join(root, "apple", "bin", "RexMacros"),
      modulemap: join(appleSources, "RexCoreC", "module.modulemap"),
    },
    templates: join(root, "templates"),
  };
}

/** The `@improvelabs/rex` an app at `projectRoot` installed, else the one running. */
export function rexPathsFor(projectRoot: string): RexPaths {
  for (const dir of nodeModulePaths(projectRoot)) {
    const candidate = join(dir, PACKAGE_NAME);
    if (existsSync(join(candidate, "package.json"))) return rexPaths(realpath(candidate));
  }
  return rexPaths();
}

/** Node's lookup directories for a package required from `dir` (as `Module._nodeModulePaths`). */
export function nodeModulePaths(dir: string): string[] {
  const paths: string[] = [];
  for (let current = resolve(dir); ; current = dirname(current)) {
    if (basename(current) !== "node_modules") {
      paths.push(join(current, "node_modules"));
    }
    if (dirname(current) === current) return paths;
  }
}

export function realpath(path: string): string {
  return realpathSync.native(path);
}
