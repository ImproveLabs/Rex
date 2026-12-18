// rexc-codegen, found as the CLI runs it: $REXC_CODEGEN, the platform package, or built from the package's crates.
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import type { RexcPaths } from "./paths.ts";

export function platformPackageName(platform = process.platform, arch = process.arch): string {
  return `@improvelabs/rexc-${platform}-${arch}`;
}

const exe = (name: string) => (process.platform === "win32" ? `${name}.exe` : name);

/** The prebuilt binary in the platform package, when it is installed. */
function prebuilt(rexc: RexcPaths): string | undefined {
  try {
    const manifest = createRequire(join(rexc.root, "package.json")).resolve(`${platformPackageName()}/package.json`);
    if (JSON.parse(readFileSync(manifest, "utf8")).version !== rexc.version) return undefined;
    const binary = join(dirname(manifest), "bin", exe("rexc-codegen"));
    return existsSync(binary) ? binary : undefined;
  } catch {
    return undefined;
  }
}

/** Builds rexc-codegen from the crates Rexc ships, and returns the executable Cargo reports. */
export function buildCodegen(rexc: RexcPaths, targetDir: string): string {
  const result = spawnSync(
    process.env.CARGO ?? "cargo",
    ["build", "--release", "-p", "rexc-codegen", "--bin", "rexc-codegen", "--message-format=json-render-diagnostics"],
    {
      cwd: rexc.crates,
      env: { ...process.env, CARGO_TARGET_DIR: process.env.CARGO_TARGET_DIR ?? targetDir },
      stdio: ["ignore", "pipe", "inherit"],
      encoding: "utf8",
      maxBuffer: 256 * 1024 * 1024,
    },
  );
  if (result.status !== 0) throw new Error(`building rexc-codegen in ${rexc.crates} failed (exit ${result.status})`);
  for (const line of result.stdout.split("\n").reverse()) {
    if (!line.startsWith("{")) continue;
    const message = JSON.parse(line) as { reason: string; executable?: string | null; target?: { name: string } };
    if (message.reason === "compiler-artifact" && message.target?.name === "rexc-codegen" && message.executable) {
      return message.executable;
    }
  }
  throw new Error("cargo reported no rexc-codegen executable");
}

export function codegenTargetDir(rexc: RexcPaths, projectRoot?: string): string {
  if (rexc.checkout) return join(rexc.crates, "target");
  return projectRoot ? join(projectRoot, ".rexc", "target") : join(tmpdir(), "rexc-codegen-target");
}

export function findCodegen(rexc: RexcPaths, targetDir = codegenTargetDir(rexc)): string {
  return process.env.REXC_CODEGEN || prebuilt(rexc) || buildCodegen(rexc, targetDir);
}

/** Runs rexc-codegen in the crate's directory, so Cargo reads the crate's own workspace and its patches. */
export function runCodegen(binary: string, args: string[], cwd: string): number {
  const result = spawnSync(binary, args, { cwd, stdio: "inherit" });
  if (result.error) throw result.error;
  return result.status ?? 1;
}
