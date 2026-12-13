// Stages the publishable @improvelabs/rex package into dist/ (compiled JS + declarations, Android Gradle
// plugin + :rex-link + Maven repository, Apple CocoaPods hook + RexCore sources + RexMacros, Rust crate
// sources, and templates) and the per-platform @improvelabs/rex-<os>-<cpu> rex-codegen packages under
// dist/platforms/.
import { chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import pkg from "../package.json" with { type: "json" };

const PLATFORMS = [
  { os: "darwin", cpu: "arm64" },
  { os: "darwin", cpu: "x64" },
  { os: "linux", cpu: "x64", libc: "glibc" },
  { os: "linux", cpu: "arm64", libc: "glibc" },
  { os: "win32", cpu: "x64" },
] as const;

const RUST_CRATES = ["rex", "rex-macros", "rex-buffer", "rex-decl", "rex-codegen"] as const;

function option(name: string): string | undefined {
  const idx = process.argv.indexOf(name);
  return idx >= 0 ? process.argv[idx + 1] : undefined;
}

const nodeRoot = resolve(import.meta.dir, "..");
const repoRoot = resolve(nodeRoot, "../..");
const distDir = join(nodeRoot, "dist");

const version = option("--version") ?? pkg.version;
const mavenDir = option("--maven") ?? (existsSync(join(repoRoot, "maven")) ? join(repoRoot, "maven") : undefined);
const macrosBin =
  option("--macros") ??
  (existsSync(join(repoRoot, "rex-apple/.build/release/RexMacros"))
    ? join(repoRoot, "rex-apple/.build/release/RexMacros")
    : undefined);
const codegenDir = option("--codegen-dir");

const { private: _sourceOnly, scripts: _scripts, devDependencies: _devDeps, files: _files, ...metadata } = pkg;
const compiled = (paths: Record<string, string>) =>
  Object.fromEntries(
    Object.entries(paths).map(([key, path]) => [key, path.endsWith(".ts") ? path.replace(/\.ts$/, ".js") : path]),
  );

const bin = compiled(pkg.bin);
for (const path of Object.values(bin)) chmodSync(join(distDir, path), 0o755);
for (const file of ["README.md", "LICENSE"]) copyFileSync(join(nodeRoot, file), join(distDir, file));

// Android: Gradle autolinking plugin, :rex-link, and optional built Maven repository.
const ignoreGradle = (src: string) => !src.endsWith("/.gradle") && !src.endsWith("/build") && !src.includes("/.gradle/");
cpSync(join(nodeRoot, "android/autolinking"), join(distDir, "android/autolinking"), { recursive: true, filter: ignoreGradle });
cpSync(join(nodeRoot, "android/link"), join(distDir, "android/link"), { recursive: true, filter: ignoreGradle });
if (mavenDir && existsSync(mavenDir)) {
  cpSync(mavenDir, join(distDir, "android/maven"), { recursive: true });
}

// Apple: CocoaPods hook, RexCore podspec + sources, and optional RexMacros binary.
mkdirSync(join(distDir, "apple"), { recursive: true });
copyFileSync(join(nodeRoot, "apple/rex_modules.rb"), join(distDir, "apple/rex_modules.rb"));
copyFileSync(join(repoRoot, "rex-apple/RexCore.podspec"), join(distDir, "apple/RexCore.podspec"));
for (const dir of ["RexCore", "RexCoreC", "rex-jsi", "RexExpoJSI"]) {
  cpSync(join(repoRoot, "rex-apple/Sources", dir), join(distDir, "apple", dir), { recursive: true });
}
if (macrosBin && existsSync(macrosBin)) {
  mkdirSync(join(distDir, "apple/bin"), { recursive: true });
  copyFileSync(macrosBin, join(distDir, "apple/bin/RexMacros"));
  chmodSync(join(distDir, "apple/bin/RexMacros"), 0o755);
}

// Rust: crate sources as a self-contained workspace for Cargo path patches and rex-codegen fallback builds.
mkdirSync(join(distDir, "rust"), { recursive: true });
const ignoreTarget = (src: string) => !src.endsWith("/target") && !src.includes("/target/");
for (const crate of RUST_CRATES) {
  cpSync(join(repoRoot, "rust", crate), join(distDir, "rust", crate), { recursive: true, filter: ignoreTarget });
}
if (existsSync(join(repoRoot, "rust/Cargo.lock"))) {
  copyFileSync(join(repoRoot, "rust/Cargo.lock"), join(distDir, "rust/Cargo.lock"));
}
writeFileSync(
  join(distDir, "rust/Cargo.toml"),
  `[workspace]\nmembers = [${RUST_CRATES.map((c) => `"${c}"`).join(", ")}]\nresolver = "2"\n`,
);

// Templates for `rex new`.
cpSync(join(nodeRoot, "templates"), join(distDir, "templates"), { recursive: true });

const optionalDependencies = Object.fromEntries(
  PLATFORMS.map((p) => [`@improvelabs/rex-${p.os}-${p.cpu}`, version]),
);

writeFileSync(
  join(distDir, "package.json"),
  JSON.stringify(
    {
      ...metadata,
      version,
      exports: compiled(pkg.exports),
      bin,
      files: ["src", "bin", "android", "apple", "rust", "templates", "README.md", "LICENSE"],
      optionalDependencies,
    },
    null,
    2,
  ) + "\n",
);

// Platform packages for prebuilt rex-codegen binaries.
const platformsRoot = join(distDir, "platforms");
rmSync(platformsRoot, { recursive: true, force: true });
for (const platform of PLATFORMS) {
  const id = `${platform.os}-${platform.cpu}`;
  const dir = join(platformsRoot, id);
  mkdirSync(join(dir, "bin"), { recursive: true });
  const exe = platform.os === "win32" ? "rex-codegen.exe" : "rex-codegen";
  const srcBin = codegenDir ? join(codegenDir, id, exe) : undefined;
  if (srcBin && existsSync(srcBin)) {
    const destBin = join(dir, "bin", exe);
    copyFileSync(srcBin, destBin);
    if (platform.os !== "win32") chmodSync(destBin, 0o755);
  }
  copyFileSync(join(nodeRoot, "LICENSE"), join(dir, "LICENSE"));
  writeFileSync(
    join(dir, "README.md"),
    `# @improvelabs/rex-${id}\n\nPrebuilt \`rex-codegen\` binary for ${id}, installed as an optional dependency of \`@improvelabs/rex\`.\n`,
  );
  writeFileSync(
    join(dir, "package.json"),
    JSON.stringify(
      {
        name: `@improvelabs/rex-${id}`,
        version,
        description: `Prebuilt rex-codegen binary for ${id}`,
        license: metadata.license,
        repository: metadata.repository,
        os: [platform.os],
        cpu: [platform.cpu],
        ...("libc" in platform ? { libc: [platform.libc] } : {}),
        files: ["bin", "README.md", "LICENSE"],
      },
      null,
      2,
    ) + "\n",
  );
}
