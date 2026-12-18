/**
 * The diff a codemod package makes to the commit checked out in `repos/<repo>`, as `git diff` prints it. Each codemod
 * package's test compares it with its committed `__tests__/expected.patch`, the reviewable record of what Rexc changes
 * upstream, and checks that a second run changes nothing.
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { parsePatchConfig } from "#patch-config";
import { runCodemod } from "#patch-repos";
import { REPOS, git, repoCommit } from "#repos";

export interface CodemodDiffOptions {
  /** The codemod package's directory. */
  directory: string;
  /** Run the codemod a second time; the diff must be the same. */
  twice?: boolean;
}

export function codemodDiff(options: CodemodDiffOptions): string {
  const configPath = path.join(options.directory, "patch.json");
  const config = parsePatchConfig(readFileSync(configPath, "utf8"), configPath);
  const repoDirectory = path.join(REPOS, config.repo);
  const commit = repoCommit(config.repo);
  const work = mkdtempSync(path.join(tmpdir(), "rexc-codemod-diff-"));
  try {
    for (const bundle of config.bundles) {
      const source = git(["show", `${commit}:${bundle.path}`], repoDirectory);
      for (const side of ["a", "b"]) {
        const file = path.join(work, side, bundle.path);
        mkdirSync(path.dirname(file), { recursive: true });
        writeFileSync(file, source);
      }
      const target = path.join(work, "b", bundle.path);
      runCodemod(path.join(options.directory, "codemod.ts"), target, bundle.language);
      if (options.twice === true)
        runCodemod(path.join(options.directory, "codemod.ts"), target, bundle.language);
    }
    const result = Bun.spawnSync(
      // With empty prefixes the sides read `a/<path>` and `b/<path>`, as in a diff of the repository.
      ["git", "diff", "--no-index", "--no-color", "--src-prefix=", "--dst-prefix=", "a", "b"],
      {
        cwd: work,
        stdout: "pipe",
        stderr: "pipe",
      },
    );
    // `git diff --no-index` exits 1 when the trees differ.
    if (result.exitCode > 1) throw new Error(`git diff failed: ${result.stderr.toString()}`);
    return result.stdout.toString();
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}
