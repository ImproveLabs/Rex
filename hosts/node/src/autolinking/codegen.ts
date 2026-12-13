// rex-codegen, found as the CLI runs it: $REX_CODEGEN, the platform package, or built from the package's crates.
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import type { RexPaths } from "./paths.ts";

export function platformPackageName(platform = process.platform, arch = process.arch): string {
  return `@improvelabs/rex-${platform}-${arch}`;
}

const exe = (name: string) => (process.platform === "win32" ? `${name}.exe` : name);

/** The prebuilt binary in the platform package, when it is installed. */
function prebuilt(rex: RexPaths): string | undefined {
  try {
    const manifest = createRequire(join(rex.root, "package.json")).resolve(`${platformPackageName()}/package.json`);
    if (JSON.parse(readFileSync(manifest, "utf8")).version !== rex.version) return undefined;
    const binary = join(dirname(manifest), "bin", exe("rex-codegen"));
    return existsSync(binary) ? binary : undefined;
  } catch {
    return undefined;
  }
}

/** Builds rex-codegen from the crates Rex ships, and returns the executable Cargo reports. */
export function buildCodegen(rex: RexPaths, targetDir: string): string {
  const result = spawnSync(
    process.env.CARGO ?? "cargo",
    ["build", "--release", "-p", "rex-codegen", "--bin", "rex-codegen", "--message-format=json-render-diagnostics"],
    {
      cwd: rex.crates,
      env: { ...process.env, CARGO_TARGET_DIR: process.env.CARGO_TARGET_DIR ?? targetDir },
      stdio: ["ignore", "pipe", "inherit"],
      encoding: "utf8",
      maxBuffer: 256 * 1024 * 1024,
    },
  );
  if (result.status !== 0) throw new Error(`building rex-codegen in ${rex.crates} failed (exit ${result.status})`);
  for (const line of result.stdout.split("\n").reverse()) {
    if (!line.startsWith("{")) continue;
    const message = JSON.parse(line) as { reason: string; executable?: string | null; target?: { name: string } };
    if (message.reason === "compiler-artifact" && message.target?.name === "rex-codegen" && message.executable) {
      return message.executable;
    }
  }
  throw new Error("cargo reported no rex-codegen executable");
}

export function codegenTargetDir(rex: RexPaths, projectRoot?: string): string {
  if (rex.checkout) return join(rex.crates, "target");
  return projectRoot ? join(projectRoot, ".rex", "target") : join(tmpdir(), "rex-codegen-target");
}

export function findCodegen(rex: RexPaths, targetDir = codegenTargetDir(rex)): string {
  return process.env.REX_CODEGEN || prebuilt(rex) || buildCodegen(rex, targetDir);
}

/** Runs rex-codegen in the crate's directory, so Cargo reads the crate's `.cargo/config.toml` (its `rex` registry). */
export function runCodegen(binary: string, args: string[], cwd: string): number {
  const result = spawnSync(binary, args, { cwd, stdio: "inherit" });
  if (result.error) throw result.error;
  return result.status ?? 1;
}
