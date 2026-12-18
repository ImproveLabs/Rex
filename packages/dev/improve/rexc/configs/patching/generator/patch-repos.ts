/**
 * `vpx _patch-repos [repo …]`: writes `repos.gen/<repo>` for each submodule in `repos/`: the files of the commit
 * checked out there, with every codemod in `configs/patching/codemods` that names the repository run on its declared
 * files. Gradle and SwiftPM build the copy; the submodule itself is never edited.
 *
 * A copy is rewritten only when its commit or a codemod changed (`repos.gen/<repo>.stamp.json`), so builds keep
 * their caches. A declared file that is missing, or that a codemod leaves unchanged, fails the run: upstream moved
 * it, or the codemod's anchors drifted, and a copy missing that edit would build without Rexc's change.
 */
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { lock } from "@-/com.npmjs.proper-lockfile";
import { discoverCodemods, type CodemodPackage } from "#patch-config";
import { REPOS_GEN, ROOT, git, listRepos, pinnedCommit, repoCommit } from "#repos";

export interface PatchReposOptions {
  /** Repository names in `repos/`; all of them when empty. */
  selectors: readonly string[];
  /** Rewrite copies that are up to date. */
  force?: boolean;
}

interface Stamp {
  commit: string;
  digest: string;
}

/** The codemod CLI installed in the workspace (the `codemod` devDependency). */
function codemodBinary(): string {
  const binary = path.join(ROOT, "node_modules", ".bin", "codemod");
  if (!existsSync(binary))
    throw new Error("The codemod CLI is not installed. Run `vp install` first.");
  return binary;
}

/** Runs a jssg codemod on one file, in place. A codemod that throws fails the run. */
export function runCodemod(codemod: string, target: string, language: string): void {
  const result = Bun.spawnSync(
    [
      codemodBinary(),
      "jssg",
      "run",
      "--target",
      target,
      "--language",
      language,
      // The target is outside the codemod's own package.
      "--allow-fs",
      "--allow-dirty",
      "--no-interactive",
      codemod,
    ],
    { cwd: ROOT, stdout: "pipe", stderr: "pipe" },
  );
  if (result.exitCode !== 0) {
    const report = Bun.stripANSI(`${result.stdout.toString()}${result.stderr.toString()}`);
    throw new Error(
      `codemod ${path.basename(path.dirname(codemod))} on ${target} failed:\n${report.trim()}`,
    );
  }
}

/** The source files under `directory`, sorted: what a codemod run can read, without tests and dependencies. */
function sourceFiles(directory: string): string[] {
  return readdirSync(directory, { recursive: true, encoding: "utf8" })
    .filter((file) => /\.(ts|json)$/.test(file) && !/(^|\/)(node_modules|__tests__)\//.test(file))
    .sort()
    .map((file) => path.join(directory, file));
}

/** A hash of everything that decides a repository's patched copy, apart from its commit. */
function digest(codemods: readonly CodemodPackage[]): string {
  const hash = createHash("sha256");
  // The generator, the edit engine the codemods import, and each codemod package with every module it imports.
  const shared = [import.meta.dir, path.resolve(import.meta.dir, "../anchored-edits")];
  for (const directory of [...shared, ...codemods.map((pkg) => pkg.directory)]) {
    for (const file of sourceFiles(directory)) hash.update(file).update(readFileSync(file));
  }
  return hash.digest("hex");
}

/** Writes the files of `commit` into `destination` without touching the submodule's index or working tree. */
function extract(repoDirectory: string, commit: string, destination: string): void {
  const index = path.join(
    tmpdir(),
    `rexc-patch-repos-${process.pid}-${path.basename(destination)}.index`,
  );
  try {
    const env = { ...process.env, GIT_INDEX_FILE: index };
    for (const args of [
      ["read-tree", commit],
      ["checkout-index", "--all", `--prefix=${destination}/`],
    ]) {
      const result = Bun.spawnSync(["git", ...args], {
        cwd: repoDirectory,
        env,
        stdout: "pipe",
        stderr: "pipe",
      });
      if (result.exitCode !== 0)
        throw new Error(`git ${args[0]} failed: ${result.stderr.toString().trim()}`);
    }
  } finally {
    rmSync(index, { force: true });
  }
}

function readStamp(file: string): Stamp | undefined {
  try {
    return JSON.parse(readFileSync(file, "utf8")) as Stamp;
  } catch {
    return undefined;
  }
}

function patchRepo(name: string, codemods: readonly CodemodPackage[], force: boolean): void {
  const commit = repoCommit(name);
  const pinned = pinnedCommit(name);
  if (pinned !== undefined && pinned !== commit) {
    console.warn(
      `repos/${name} has ${commit.slice(0, 10)} checked out, not the pinned ${pinned.slice(0, 10)}.`,
    );
  }
  if (
    git(
      ["status", "--porcelain", "--untracked-files=no"],
      path.join(ROOT, "repos", name),
    ).trim() !== ""
  ) {
    console.warn(
      `repos/${name} has uncommitted changes, which repos.gen/${name} leaves out: it copies the commit.`,
    );
  }
  const output = path.join(REPOS_GEN, name);
  const stampFile = path.join(REPOS_GEN, `${name}.stamp.json`);
  const stamp: Stamp = { commit, digest: digest(codemods) };
  const previous = readStamp(stampFile);
  if (
    !force &&
    existsSync(output) &&
    previous?.commit === stamp.commit &&
    previous.digest === stamp.digest
  ) {
    console.log(`repos.gen/${name} is up to date (${commit.slice(0, 10)}).`);
    return;
  }

  const staging = path.join(REPOS_GEN, `.${name}.staging`);
  rmSync(staging, { recursive: true, force: true });
  extract(path.join(ROOT, "repos", name), commit, staging);
  for (const pkg of codemods) {
    for (const bundle of pkg.config.bundles) {
      const target = path.join(staging, bundle.path);
      if (!existsSync(target)) {
        throw new Error(
          `${name}@${commit.slice(0, 10)}: ${bundle.path}, which ${pkg.name} edits, does not exist. Upstream moved, ` +
            `renamed or removed it: update codemods/${pkg.name}/patch.json, or drop the bundle.`,
        );
      }
      const before = readFileSync(target, "utf8");
      runCodemod(pkg.codemod, target, bundle.language);
      if (readFileSync(target, "utf8") === before) {
        throw new Error(
          `${name}@${commit.slice(0, 10)}: ${pkg.name} left ${bundle.path} unchanged. Its anchors no longer match ` +
            "upstream: update them, or drop the bundle.",
        );
      }
    }
  }
  rmSync(stampFile, { force: true });
  rmSync(output, { recursive: true, force: true });
  renameSync(staging, output);
  writeFileSync(stampFile, `${JSON.stringify(stamp, undefined, 2)}\n`);
  const edited = codemods.reduce((count, pkg) => count + pkg.config.bundles.length, 0);
  console.log(`Wrote repos.gen/${name} (${commit.slice(0, 10)}, ${edited} file(s) patched).`);
}

/** Writes the selected repositories' patched copies, one run at a time. */
export async function patchRepos(options: PatchReposOptions): Promise<void> {
  const repos = listRepos();
  const unknown = options.selectors.filter((selector) => !repos.includes(selector));
  if (unknown.length > 0) {
    throw new Error(
      `No submodule repos/${unknown.join(", repos/")}. Available: ${repos.join(", ")}`,
    );
  }
  const selected =
    options.selectors.length === 0
      ? repos
      : repos.filter((name) => options.selectors.includes(name));
  const codemods = discoverCodemods();
  const orphaned = codemods.filter((pkg) => !repos.includes(pkg.config.repo));
  if (orphaned.length > 0) {
    throw new Error(
      `No submodule for codemod(s): ${orphaned.map((pkg) => `${pkg.name} (${pkg.config.repo})`).join(", ")}`,
    );
  }

  mkdirSync(REPOS_GEN, { recursive: true });
  // Waits up to 10 minutes for another run, whose lock goes stale 10 s after it dies.
  const release = await lock(REPOS_GEN, {
    realpath: false,
    retries: { retries: 600, factor: 1, minTimeout: 1_000, maxTimeout: 1_000 },
  });
  try {
    for (const name of selected) {
      patchRepo(
        name,
        codemods.filter((pkg) => pkg.config.repo === name),
        options.force === true,
      );
    }
  } finally {
    await release();
  }
}
