// Stages the publishable @improvelabs/rexc package into dist/ (compiled JS + declarations, Android Gradle
// plugin + :rex-link + Maven repository, Apple CocoaPods hook + RexCore sources + RexMacros, Rust crate
// sources, and templates) and the per-platform @improvelabs/rexc-<os>-<cpu> rex-codegen packages under
// dist/platforms/.
import { chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import semver from "semver";
import { REX_CRATES } from "../src/autolinking/crate.ts";
import pkg from "../package.json" with { type: "json" };

const PLATFORMS = [
  { os: "darwin", cpu: "arm64" },
  { os: "darwin", cpu: "x64" },
  { os: "linux", cpu: "x64", libc: "glibc" },
  { os: "linux", cpu: "arm64", libc: "glibc" },
  { os: "win32", cpu: "x64" },
] as const;

const { values } = parseArgs({
  options: {
    version: { type: "string" },
    maven: { type: "string" },
    macros: { type: "string" },
    "codegen-dir": { type: "string" },
  },
});

const nodeRoot = resolve(import.meta.dir, "..");
const repoRoot = resolve(nodeRoot, "../..");
const distDir = join(nodeRoot, "dist");

const version = values.version ?? pkg.version;
if (semver.valid(version) !== version) throw new Error(`invalid release version: ${version}`);
const mavenDir = values.maven ?? [join(nodeRoot, "android/maven"), join(repoRoot, "maven")].find(existsSync);
// SwiftPM links a macro target built as a dependency as `<name>-tool`.
const macrosBin =
  values.macros ??
  ["RexMacros", "RexMacros-tool"].map((name) => join(repoRoot, "rex-apple/.build/release", name)).find(existsSync);
const codegenDir = values["codegen-dir"];

// tsc moves the directive inside its extension helper. Metro only checks the start of
// the import argument, so move just the comment and keep the rewrite for relative URLs.
const readyPath = join(distDir, "src/web/ready.js");
const ready = readFileSync(readyPath, "utf8").replace(
  "import(__rewriteRelativeImportExtension(/* @metro-ignore */ ",
  "import(/* @metro-ignore */ __rewriteRelativeImportExtension(",
);
if (!ready.includes("import(/* @metro-ignore */ ")) throw new Error("Missing Metro directive on the web glue import");
writeFileSync(readyPath, ready);

for (const part of ["android", "apple", "crates", "templates", "platforms"]) {
  rmSync(join(distDir, part), { recursive: true, force: true });
}

const { private: _sourceOnly, scripts: _scripts, devDependencies: _devDeps, files: _files, workspaces: _workspaces, ...metadata } = pkg;
type ExportEntry = string | { browser?: string; default: string };
const compiled = (paths: Record<string, ExportEntry>) =>
  Object.fromEntries(
    Object.entries(paths).map(([key, path]) => {
      if (typeof path === "string") {
        return [key, path.endsWith(".ts") ? path.replace(/\.ts$/, ".js") : path];
      }
      const out: { browser?: string; default: string } = {
        default: path.default.endsWith(".ts") ? path.default.replace(/\.ts$/, ".js") : path.default,
      };
      if (path.browser) out.browser = path.browser.endsWith(".ts") ? path.browser.replace(/\.ts$/, ".js") : path.browser;
      return [key, out];
    }),
  );

const bin = compiled(pkg.bin);
for (const path of Object.values(bin)) {
  if (typeof path === "string") chmodSync(join(distDir, path), 0o755);
}
for (const file of ["README.md", "LICENSE"]) copyFileSync(join(nodeRoot, file), join(distDir, file));
copyFileSync(join(repoRoot, "NOTICE"), join(distDir, "NOTICE"));

// Android: Gradle autolinking plugin, :rex-link, and optional built Maven repository.
const ignoreGradle = (src: string) => ![".gradle", ".cxx", ".kotlin", "build"].includes(basename(src));
cpSync(join(nodeRoot, "android/autolinking"), join(distDir, "android/autolinking"), { recursive: true, filter: ignoreGradle });
cpSync(join(nodeRoot, "android/link"), join(distDir, "android/link"), { recursive: true, filter: ignoreGradle });
// Mirror the cpp classifier's layout so standalone apps can compile the same bridge as Expo: upstream's sources with
// Rex's changes (repos.gen, from `vp install`), then Rex's own beside them.
const androidUpstream = join(repoRoot, "repos.gen/expo-modules-v2-android");
const androidRex = join(repoRoot, "packages/dev/improve/rex/android");
for (const source of ["api", "react"]) {
  for (const lang of ["cpp", "kotlin"]) {
    cpSync(join(androidUpstream, source, "src/main", lang), join(distDir, "android", lang), { recursive: true });
    if (existsSync(join(androidRex, source, lang))) {
      cpSync(join(androidRex, source, lang), join(distDir, "android", lang), { recursive: true });
    }
  }
}
cpSync(join(repoRoot, "rex-apple/Sources/rex-jsi"), join(distDir, "android/cpp/rex-jsi"), { recursive: true });
copyFileSync(join(repoRoot, "repos/expo-modules-v2-android/LICENSE.txt"), join(distDir, "android/LICENSE.txt"));
if (mavenDir) {
  cpSync(mavenDir, join(distDir, "android/maven"), { recursive: true });
}

// Apple: CocoaPods hook, RexCore podspec + sources, and optional RexMacros binary.
mkdirSync(join(distDir, "apple"), { recursive: true });
copyFileSync(join(repoRoot, "repos/expo-modules-macros/LICENSE"), join(distDir, "apple/LICENSE"));
copyFileSync(join(nodeRoot, "apple/rex_modules.rb"), join(distDir, "apple/rex_modules.rb"));
copyFileSync(join(repoRoot, "rex-apple/RexCore.podspec"), join(distDir, "apple/RexCore.podspec"));
for (const dir of ["RexCore", "RexCoreC", "rex-jsi", "RexExpoJSI", "RexCNodeAPI", "RexNodeAPI"]) {
  cpSync(join(repoRoot, "rex-apple/Sources", dir), join(distDir, "apple", dir), { recursive: true });
}
// Swift Package Manager: RexCore and the Node half, with the macros taken from bin/RexMacros.
copyFileSync(join(nodeRoot, "apple/Package.swift"), join(distDir, "apple/Package.swift"));
if (macrosBin) {
  mkdirSync(join(distDir, "apple/bin"), { recursive: true });
  copyFileSync(macrosBin, join(distDir, "apple/bin/RexMacros"));
  chmodSync(join(distDir, "apple/bin/RexMacros"), 0o755);
}

// Crates: sources as a self-contained workspace for Cargo path patches and rex-codegen fallback builds.
mkdirSync(join(distDir, "crates"), { recursive: true });
const ignoreTarget = (src: string) => !src.endsWith("/target") && !src.includes("/target/");
for (const crate of REX_CRATES) {
  cpSync(join(repoRoot, "crates", crate), join(distDir, "crates", crate), { recursive: true, filter: ignoreTarget });
}
if (existsSync(join(repoRoot, "crates/Cargo.lock"))) {
  copyFileSync(join(repoRoot, "crates/Cargo.lock"), join(distDir, "crates/Cargo.lock"));
}
writeFileSync(
  join(distDir, "crates/Cargo.toml"),
  `[workspace]\nmembers = [${REX_CRATES.map((c) => `"${c}"`).join(", ")}]\nresolver = "2"\n`,
);

// Templates for `rex new`.
cpSync(join(nodeRoot, "templates"), join(distDir, "templates"), { recursive: true });

// Expo's own host needs the same instance-sharing changes as the source examples. Its plugin is
// an independent Gradle build, so resolve the app's installed Maven repository from that build too.
const androidPatch = readFileSync(join(repoRoot, "packages/dev/improve/rex/android/rex-expo-app/expo-modules-core-59.patch"), "utf8")
  .replace("app's rex/maven by create-app.sh. This directory is <app>/node_modules/expo-modules-core/expo-module-gradle-plugin.",
    "app's installed @improvelabs/rexc package.")
  .replace('rootDir.resolve("../../../rex/maven")',
    `File(providers.exec { workingDir(gradle.startParameter.currentDir); commandLine("node", "-p", "require.resolve('@improvelabs/rexc/package.json')") }.standardOutput.asText.get().trim()).parentFile.resolve("android/maven")`);
const applePatch = readFileSync(join(repoRoot, "rex-apple/patches/expo-modules-core+59.0.3.patch"), "utf8");
writeFileSync(join(distDir, "expo-modules-core+59.0.3.patch"), androidPatch + applePatch);

const optionalDependencies = Object.fromEntries(
  PLATFORMS.map((p) => [`@improvelabs/rexc-${p.os}-${p.cpu}`, version]),
);

writeFileSync(
  join(distDir, "package.json"),
  JSON.stringify(
    {
      ...metadata,
      version,
      exports: compiled(pkg.exports),
      bin,
      files: ["src", "bin", "android", "apple", "crates", "templates", "expo-modules-core+59.0.3.patch", "README.md", "LICENSE", "NOTICE"],
      optionalDependencies,
    },
    null,
    2,
  ) + "\n",
);

// Platform packages for prebuilt rex-codegen binaries.
const platformsRoot = join(distDir, "platforms");
for (const platform of PLATFORMS) {
  const id = `${platform.os}-${platform.cpu}`;
  const dir = join(platformsRoot, id);
  mkdirSync(join(dir, "bin"), { recursive: true });
  const exe = platform.os === "win32" ? "rex-codegen.exe" : "rex-codegen";
  const srcBin = codegenDir ? join(codegenDir, id, exe) : undefined;
  if (srcBin) {
    const destBin = join(dir, "bin", exe);
    copyFileSync(srcBin, destBin);
    if (platform.os !== "win32") chmodSync(destBin, 0o755);
  }
  copyFileSync(join(nodeRoot, "LICENSE"), join(dir, "LICENSE"));
  writeFileSync(
    join(dir, "README.md"),
    `# @improvelabs/rexc-${id}\n\nPrebuilt \`rex-codegen\` binary for ${id}, installed as an optional dependency of \`@improvelabs/rexc\`.\n`,
  );
  writeFileSync(
    join(dir, "package.json"),
    JSON.stringify(
      {
        name: `@improvelabs/rexc-${id}`,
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
