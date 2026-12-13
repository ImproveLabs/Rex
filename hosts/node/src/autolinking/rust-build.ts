// `rex rust build`: the link crate built for Android (per ABI, with the NDK's toolchain, as cargo-ndk sets it up)
// or for Apple (per architecture, merged with lipo), at the paths Cargo reports.
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { join, resolve } from "node:path";
import { type LinkCrate, linkCrate, writeLinkCrate } from "./link.ts";
import type { Resolution } from "./resolve.ts";

export type Profile = "debug" | "release";

export const ANDROID_ABIS: Record<string, { triple: string; clang: string }> = {
  "arm64-v8a": { triple: "aarch64-linux-android", clang: "aarch64-linux-android" },
  "armeabi-v7a": { triple: "armv7-linux-androideabi", clang: "armv7a-linux-androideabi" },
  x86: { triple: "i686-linux-android", clang: "i686-linux-android" },
  x86_64: { triple: "x86_64-linux-android", clang: "x86_64-linux-android" },
};

/** Xcode's PLATFORM_NAME and ARCHS to Rust targets. */
export const APPLE_TARGETS: Record<string, Record<string, string>> = {
  iphoneos: { arm64: "aarch64-apple-ios" },
  iphonesimulator: { arm64: "aarch64-apple-ios-sim", x86_64: "x86_64-apple-ios" },
  macosx: { arm64: "aarch64-apple-darwin", x86_64: "x86_64-apple-darwin" },
  xros: { arm64: "aarch64-apple-visionos" },
  xrsimulator: { arm64: "aarch64-apple-visionos-sim" },
};

export interface AndroidBuild {
  abis: string[];
  ndk: string;
  minSdk: number;
  profile: Profile;
  out: string;
}

export interface AppleBuild {
  sdk: string;
  archs: string[];
  profile: Profile;
  out: string;
}

const envKey = (triple: string) => triple.toUpperCase().replaceAll("-", "_");

function ndkHostTag(): string {
  if (process.platform === "darwin") return "darwin-x86_64";
  if (process.platform === "win32") return "windows-x86_64";
  return "linux-x86_64";
}

/** The environment cargo-ndk sets for one target: linker, C compiler and archiver from the NDK, at `minSdk`. */
export function androidEnv(ndk: string, abi: string, minSdk: number): Record<string, string> {
  const target = ANDROID_ABIS[abi];
  if (!target) throw new Error(`unknown Android ABI ${abi} (known: ${Object.keys(ANDROID_ABIS).join(", ")})`);
  const bin = join(ndk, "toolchains", "llvm", "prebuilt", ndkHostTag(), "bin");
  const exe = process.platform === "win32" ? ".cmd" : "";
  const clang = join(bin, `${target.clang}${minSdk}-clang${exe}`);
  if (!existsSync(clang)) throw new Error(`no NDK clang at ${clang}: is ${ndk} an NDK with API ${minSdk}?`);
  const key = envKey(target.triple);
  const underscored = target.triple.replaceAll("-", "_");
  return {
    ANDROID_NDK_HOME: ndk,
    ANDROID_NDK_ROOT: ndk,
    [`CARGO_TARGET_${key}_LINKER`]: clang,
    // 16 KB pages (Android 15): the loader rejects a library aligned to 4 KB on those devices.
    [`CARGO_TARGET_${key}_RUSTFLAGS`]: "-C link-arg=-Wl,-z,max-page-size=16384",
    [`CC_${underscored}`]: clang,
    [`CXX_${underscored}`]: join(bin, `${target.clang}${minSdk}-clang++${exe}`),
    [`AR_${underscored}`]: join(bin, `llvm-ar${process.platform === "win32" ? ".exe" : ""}`),
    [`RANLIB_${underscored}`]: join(bin, `llvm-ranlib${process.platform === "win32" ? ".exe" : ""}`),
  };
}

interface CargoArtifact {
  reason: string;
  target?: { name: string; kind: string[] };
  filenames?: string[];
}

/** Builds the link crate for one target and returns the artifact Cargo reports for `kind`. */
function cargoBuild(crate: LinkCrate, triple: string, kind: "cdylib" | "staticlib", profile: Profile, env: Record<string, string>, targetDir: string) {
  const args = ["rustc", "--lib", "--crate-type", kind, "--target", triple, "--message-format=json-render-diagnostics"];
  if (profile === "release") args.push("--release");
  const result = spawnSync(process.env.CARGO ?? "cargo", args, {
    cwd: crate.dir,
    env: { ...process.env, ...env, CARGO_TARGET_DIR: process.env.CARGO_TARGET_DIR ?? targetDir },
    stdio: ["ignore", "pipe", "inherit"],
    encoding: "utf8",
    maxBuffer: 256 * 1024 * 1024,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`cargo ${args.join(" ")} failed (exit ${result.status}) in ${crate.dir}`);
  const suffix = kind === "cdylib" ? /\.(so|dylib|dll)$/ : /\.(a|lib)$/;
  for (const line of result.stdout.split("\n").reverse()) {
    if (!line.startsWith("{")) continue;
    const message = JSON.parse(line) as CargoArtifact;
    if (message.reason === "compiler-artifact" && message.target?.name === crate.library) {
      const file = message.filenames?.find((f) => suffix.test(f));
      if (file) return file;
    }
  }
  throw new Error(`cargo reported no ${kind} for ${crate.library}`);
}

function copyIfChanged(from: string, to: string): boolean {
  if (existsSync(to)) {
    const [a, b] = [statSync(from), statSync(to)];
    if (a.size === b.size && readFileSync(from).equals(readFileSync(to))) return false;
  }
  copyFileSync(from, to);
  return true;
}

export function buildAndroid(resolution: Resolution, build: AndroidBuild, only?: string): string[] {
  const crate = linkCrate(resolution, { only });
  writeLinkCrate(crate, resolution.projectRoot);
  const targetDir = join(resolution.projectRoot, ".rex", "target");
  const out = resolve(build.out);
  if (!build.abis.length) throw new Error("at least one Android ABI is required");
  // --out may also contain other modules or user files. Only remove this library's stale ABI outputs.
  for (const abi of Object.keys(ANDROID_ABIS)) {
    if (!build.abis.includes(abi)) rmSync(join(out, abi, `lib${crate.library}.so`), { force: true });
  }
  return build.abis.map((abi) => {
    const env = androidEnv(build.ndk, abi, build.minSdk);
    const built = cargoBuild(crate, ANDROID_ABIS[abi]!.triple, "cdylib", build.profile, env, targetDir);
    const dest = join(out, abi, `lib${crate.library}.so`);
    mkdirSync(join(out, abi), { recursive: true });
    copyIfChanged(built, dest);
    return dest;
  });
}

/** The environment Xcode leaves that breaks Cargo: host build scripts would link against the device SDK. */
const XCODE_ENV = ["SDKROOT", "LIBRARY_PATH", "LD_RUNPATH_SEARCH_PATHS"];

export function buildApple(resolution: Resolution, build: AppleBuild, only?: string): string {
  const crate = linkCrate(resolution, { only });
  writeLinkCrate(crate, resolution.projectRoot);
  const targets = APPLE_TARGETS[build.sdk];
  if (!targets) throw new Error(`unknown Apple platform ${build.sdk} (known: ${Object.keys(APPLE_TARGETS).join(", ")})`);
  const triples = build.archs.map((arch) => {
    const triple = targets[arch];
    if (!triple) throw new Error(`no Rust target for ${arch} on ${build.sdk}`);
    return triple;
  });
  const saved = Object.fromEntries(XCODE_ENV.map((k) => [k, process.env[k]]));
  for (const key of XCODE_ENV) delete process.env[key];
  try {
    const targetDir = join(resolution.projectRoot, ".rex", "target");
    const libs = triples.map((triple) => cargoBuild(crate, triple, "staticlib", build.profile, {}, targetDir));
    const out = resolve(build.out);
    mkdirSync(out, { recursive: true });
    const dest = join(out, `lib${crate.library}.a`);
    if (libs.length === 1) {
      copyIfChanged(libs[0]!, dest);
    } else {
      mkdirSync(targetDir, { recursive: true });
      const merged = join(targetDir, `lib${crate.library}-${build.sdk}-${build.profile}.a`);
      const lipo = spawnSync("lipo", ["-create", ...libs, "-output", merged], { stdio: "inherit" });
      if (lipo.status !== 0) throw new Error("lipo failed");
      copyIfChanged(merged, dest);
    }
    return dest;
  } finally {
    for (const [key, value] of Object.entries(saved)) if (value !== undefined) process.env[key] = value;
  }
}

/** Xcode's build settings for `buildApple`, from its environment. */
export function appleBuildFromXcode(env: NodeJS.ProcessEnv, out: string): AppleBuild {
  const sdk = env.PLATFORM_NAME;
  if (!sdk) throw new Error("PLATFORM_NAME is not set: pass --sdk, or run from an Xcode build phase");
  return {
    sdk,
    archs: (env.ARCHS ?? "arm64").split(/\s+/).filter(Boolean),
    profile: (env.CONFIGURATION ?? "Debug").toLowerCase().startsWith("debug") ? "debug" : "release",
    out,
  };
}
