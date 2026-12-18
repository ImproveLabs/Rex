#!/usr/bin/env bun
// The services fixture on Android and iOS: builds the app's library for both (Android's cdylib, the iOS simulator's
// static archive), then runs the generated start() on an Android device in a program that owns its link crate
// (runner/), and checks that frame's provider was installed and the hooks ran in order. services.test.ts covers Bun,
// Node, the web and the Apple backend on this Mac.
//   bun __tests__/services-fixture/devices.ts [--serial <adb serial>]
// Needs the Android NDK (ANDROID_NDK_HOME, or the newest under $ANDROID_HOME/ndk), the aarch64-linux-android and
// aarch64-apple-ios-sim Rust targets, and for the run an arm64 device or emulator that adb lists.
import { spawnSync } from "node:child_process";
import { existsSync, readdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { androidEnv, buildAndroid, buildApple, linkCrate, resolveModules, writeLinkCrate } from "../../src/autolinking/index.ts";

const app = import.meta.dir;
const runner = join(app, "runner");
const serial = process.argv.includes("--serial") ? process.argv[process.argv.indexOf("--serial") + 1] : undefined;

function ndk(): string {
  const explicit = process.env.ANDROID_NDK_HOME ?? process.env.ANDROID_NDK_ROOT;
  if (explicit) return explicit;
  const root = join(process.env.ANDROID_HOME ?? join(homedir(), "Library/Android/sdk"), "ndk");
  const newest = existsSync(root) ? readdirSync(root).sort().at(-1) : undefined;
  if (!newest) throw new Error("no Android NDK: set ANDROID_NDK_HOME");
  return join(root, newest);
}

function run(command: string, args: string[], options: { cwd?: string; env?: Record<string, string> } = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd,
    env: { ...process.env, ...options.env },
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed:\n${result.stderr}${result.stdout}`);
  return result.stdout;
}

let failures = 0;
function check(label: string, actual: string, expected: string) {
  const ok = actual === expected;
  if (!ok) failures++;
  console.log(`${ok ? "ok  " : "FAIL"} ${label}${ok ? "" : `\n  expected ${JSON.stringify(expected)}\n  got      ${JSON.stringify(actual)}`}`);
}

const resolution = resolveModules(app);
const android = buildAndroid(resolution, {
  abis: ["arm64-v8a"],
  ndk: ndk(),
  minSdk: 24,
  profile: "debug",
  out: join(app, ".rexc", "android", "jniLibs"),
});
check("Android: the app's library builds", android.map((file) => file.split("/").pop()).join(), "librexc_services.so");
const apple = buildApple(resolution, { sdk: "iphonesimulator", archs: ["arm64"], profile: "debug", out: join(app, ".rexc", "apple", "lib") });
check("iOS simulator: the app's library builds", apple.split("/").pop() ?? "", "librexc_services.a");

// The program that owns its link crate, cross-compiled for the device and run there.
writeLinkCrate(linkCrate(resolveModules(runner)), runner);
const triple = "aarch64-linux-android";
run("cargo", ["build", "-q", "--target", triple], { cwd: join(runner, "rexc-services-runner"), env: androidEnv(ndk(), "arm64-v8a", 24) });
const binary = join(runner, "rexc-services-runner", "target", triple, "debug", "rexc-services-runner");
const adb = (...args: string[]) => run("adb", [...(serial ? ["-s", serial] : []), ...args]);
const remote = "/data/local/tmp/rexc-services-runner";
adb("push", binary, remote);
let output: string;
try {
  output = adb("shell", remote);
} finally {
  adb("shell", "rm", "-f", remote);
}
const lines = output.trim().split(/\r?\n/);
// No JavaScript runs in the program, so there is no libexpo-modules-v2.so to register the scene's module with, and
// start() reports false; the services are installed and the hooks run regardless. No RexcHost either: the host hook
// is skipped.
check("Android: start() without a JavaScript host", lines[0] ?? "", "start: false");
check("Android: the scene greets through frame's provider", lines[1] ?? "", "hello: Hello from frame, Rexc!");
check("Android: hooks after the crates they depend on, the host hook skipped", lines[2] ?? "", "started: scene, frame");
process.exit(failures ? 1 : 0);
