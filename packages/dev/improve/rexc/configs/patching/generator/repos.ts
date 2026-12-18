/**
 * The upstream repositories: each a Git submodule in `repos/<name>`, pinned by the superproject, and its patched
 * copy in `repos.gen/<name>`, which Gradle and SwiftPM build.
 */
import { existsSync } from "node:fs";
import path from "node:path";

/** The Rexc checkout: five levels above `packages/dev/improve/rexc/configs/patching/generator`. */
export const ROOT = path.resolve(import.meta.dir, "../../../../../../..");
export const REPOS = path.join(ROOT, "repos");
export const REPOS_GEN = path.join(ROOT, "repos.gen");

export function git(args: readonly string[], cwd = ROOT): string {
  const result = Bun.spawnSync(["git", ...args], { cwd, stdout: "pipe", stderr: "pipe" });
  if (result.exitCode !== 0) {
    throw new Error(
      `git ${args.join(" ")} (in ${cwd}) exited ${result.exitCode}: ${result.stderr.toString().trim()}`,
    );
  }
  return result.stdout.toString();
}

/** The submodules under `repos/`, by directory name, from `.gitmodules`. */
export function listRepos(): string[] {
  if (!existsSync(path.join(ROOT, ".gitmodules"))) return [];
  const paths = git([
    "config",
    "--file",
    ".gitmodules",
    "--get-regexp",
    String.raw`^submodule\..*\.path$`,
  ])
    .split("\n")
    .map((line) => line.split(" ")[1])
    .filter((value): value is string => value?.startsWith("repos/") === true);
  return paths.map((value) => value.slice("repos/".length)).sort();
}

/**
 * The commit to patch: the one checked out in `repos/<name>`. That is the pinned commit after
 * `git submodule update`, and the candidate commit while an update to upstream is being tried.
 */
export function repoCommit(name: string): string {
  const directory = path.join(REPOS, name);
  if (!existsSync(path.join(directory, ".git"))) {
    throw new Error(
      `repos/${name} is not checked out. Run: git submodule update --init repos/${name}`,
    );
  }
  return git(["rev-parse", "HEAD"], directory).trim();
}

/** The commit the superproject pins for `repos/<name>` (its index entry), or undefined if not yet added. */
export function pinnedCommit(name: string): string | undefined {
  const entry = git(["ls-files", "--stage", "--", `repos/${name}`]).trim();
  return entry.startsWith("160000 ") ? entry.split(/\s+/)[1] : undefined;
}
