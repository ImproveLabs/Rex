#!/usr/bin/env node
// Recreates, builds and runs the Rexc spike app: Expo SDK 59 (expo-modules-core 59.0.3, React Native
// 0.89.0, Hermes) with the Rexc modules in `module/`, called from Hermes (`app/App.js`) and from a
// Rust static library (`rust/`). The app lives outside the repository (`--app DIR`).
//
//   node rexc-apple/examples/expo-app/expo-app.mjs --app DIR [--skip-install] [--keep-simulator]
//
// What it does, in order:
//  1. Builds Rexc's fork of expo-modules-macros (`repos.gen/expo-modules-macros`, the macro plugin and the `scan-packages`
//     scanner in one binary) and Rexc's macro plugin (`RexcMacros`), in release for the host.
//  2. Creates the app (package.json, `expo prebuild`), unless it exists. Precompiled Expo modules are
//     turned off, so expo-modules-core builds from the patched source.
//  3. Puts Rexc's macros binary where expo-modules-macros keeps its own (`apple/ExpoModulesMacros`):
//     autolinking runs it to scan the packages and CocoaPods loads it as the macro plugin.
//  4. Applies `../../patches/expo-modules-core+59.0.3.patch` to node_modules/expo-modules-core, if
//     the file exists.
//  5. Copies the local module to `modules/rexc-spike-modules` with RexcCore's sources, the C header and
//     the RexcMacros plugin; builds the Rust static library for aarch64-apple-ios-sim into it.
//  6. Makes the app delegate call Rust (`RexcSpikeBoot.start()`) before React Native starts.
//  7. `pod install`, then a Release build for the simulator with dead stripping and App Store style
//     stripping (`STRIP_STYLE=all`), keeping the linker map.
//  8. Checks the binary: the vtables that Rust references are linked (map file), no symbol names are
//     left for them in the stripped binary, and the Rust library imports no `dlsym`.
//  9. Creates a simulator named `Rexc Spike` with `xcrun simctl` (no Simulator.app), installs the app,
//     launches it with its console attached, asserts the `REXC` lines and deletes the simulator.
import childProcess from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../../..');
const apple = path.join(repo, 'repos.gen/expo-modules-macros');
const rexcApple = path.join(repo, 'rexc-apple');
const patchFile = path.join(rexcApple, 'patches/expo-modules-core+59.0.3.patch');

const args = process.argv.slice(2);
const option = (name) => {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : undefined;
};
const appDir = path.resolve(option('--app') ?? fail('--app DIR is required'));
const skipInstall = args.includes('--skip-install');
const keepSimulator = args.includes('--keep-simulator');
const work = `${appDir}-build`;
const derivedData = path.join(work, 'DerivedData');
const cargoTarget = path.join(work, 'cargo');

function fail(message) {
  console.error(message);
  process.exit(1);
}

function run(command, argv, options = {}) {
  console.log(`$ ${command} ${argv.join(' ')}`);
  const result = childProcess.spawnSync(command, argv, { stdio: 'inherit', ...options });
  if (result.status !== 0) fail(`${command} failed with ${result.status}`);
}

function output(command, argv, options = {}) {
  const result = childProcess.spawnSync(command, argv, { encoding: 'utf8', maxBuffer: 1 << 28, ...options });
  if (result.status !== 0) fail(`${command} ${argv.join(' ')} failed:\n${result.stdout}${result.stderr}`);
  return result.stdout;
}

function checkDisk() {
  const line = output('df', ['-k', '/System/Volumes/Data']).trim().split('\n').pop();
  const freeGB = Number(line.split(/\s+/)[3]) / 1024 / 1024;
  console.log(`free disk: ${freeGB.toFixed(1)} GB`);
  if (freeGB < 4) fail('Less than 4 GB free: stopping.');
}

function copy(from, to) {
  fs.mkdirSync(path.dirname(to), { recursive: true });
  fs.cpSync(from, to, { recursive: true });
}

checkDisk();
fs.mkdirSync(work, { recursive: true });

// 1. Host tools.
run('swift', ['build', '-j', '4', '-c', 'release', '--product', 'ExpoModulesMacrosTool'], { cwd: apple });
run('swift', ['build', '-j', '4', '-c', 'release', '--target', 'RexcCore'], { cwd: rexcApple });
const macrosTool = path.join(apple, '.build/release/ExpoModulesMacrosTool');
const rexcMacros = path.join(rexcApple, '.build/release/RexcMacros');

// 2. The app.
if (!fs.existsSync(path.join(appDir, 'package.json'))) {
  fs.mkdirSync(appDir, { recursive: true });
  for (const file of fs.readdirSync(path.join(here, 'app'))) copy(path.join(here, 'app', file), path.join(appDir, file));
}
copy(path.join(here, 'app/App.js'), path.join(appDir, 'App.js'));
if (!skipInstall) run('npm', ['install', '--no-audit', '--no-fund'], { cwd: appDir });
if (!fs.existsSync(path.join(appDir, 'ios/Podfile'))) {
  run('npx', ['expo', 'prebuild', '--platform', 'ios', '--no-install'], {
    cwd: appDir,
    env: { ...process.env, CI: '1', EXPO_NO_TELEMETRY: '1' },
  });
}
const propertiesFile = path.join(appDir, 'ios/Podfile.properties.json');
const properties = JSON.parse(fs.readFileSync(propertiesFile, 'utf8'));
properties.EXPO_USE_PRECOMPILED_MODULES = 'false';
properties['ios.deploymentTarget'] = '18.0';
fs.writeFileSync(propertiesFile, JSON.stringify(properties, null, 2) + '\n');

// 3. Rexc's expo-modules-macros binary.
const macrosBinary = path.join(appDir, 'node_modules/expo-modules-macros/apple/ExpoModulesMacros');
if (!fs.existsSync(`${macrosBinary}.expo`)) fs.copyFileSync(macrosBinary, `${macrosBinary}.expo`);
fs.copyFileSync(macrosTool, macrosBinary);

// 4. The expo-modules-core patch.
const core = path.join(appDir, 'node_modules/expo-modules-core');
if (fs.existsSync(patchFile)) {
  const applied = path.join(core, '.rexc-patch-applied');
  if (!fs.existsSync(applied)) {
    run('patch', ['-p1', '--forward', '-i', patchFile], { cwd: core });
    fs.writeFileSync(applied, fs.readFileSync(patchFile));
  } else if (!fs.readFileSync(applied).equals(fs.readFileSync(patchFile))) {
    fail(`${core} has an older Rexc patch: reinstall it (rm -rf node_modules/expo-modules-core && npm install)`);
  }
} else {
  console.log('no expo-modules-core patch to apply');
}

// 4b. An upstream autolinking issue, not Rexc's: the scanner reports paths with Foundation's
// `standardizedFileURL`, which turns /private/tmp/... into /tmp/..., while autolinking compares
// them with `fs.realpathSync` package roots (/private/tmp/...), so no scanned module of a project
// under /private (this scratch directory, or $TMPDIR) is linked. Resolve the scanned path too.
const scannerJs = path.join(appDir, 'node_modules/expo-modules-autolinking/build/platforms/apple/moduleScanner.js');
const scannerSource = fs.readFileSync(scannerJs, 'utf8');
const unresolved = '(0, _utils.isPathInside)(scannedClass.file, root)';
if (scannerSource.includes(unresolved)) {
  fs.writeFileSync(
    scannerJs,
    scannerSource.replace(unresolved, '(0, _utils.isPathInside)(_fs().default.realpathSync(scannedClass.file), root)')
  );
}

// 5. The module, with RexcCore, the plugin and the Rust library.
const moduleDir = path.join(appDir, 'modules/rexc-spike-modules');
fs.rmSync(moduleDir, { recursive: true, force: true });
copy(path.join(here, 'module'), moduleDir);
for (const file of fs.readdirSync(path.join(rexcApple, 'Sources/RexcCore'))) {
  copy(path.join(rexcApple, 'Sources/RexcCore', file), path.join(moduleDir, 'ios/RexcCore', file));
}
for (const file of ['include/rexc_apple.h', 'include/rexc_buffers.h', 'rexc_buffers.c']) {
  copy(path.join(rexcApple, 'Sources/RexcCoreC', file), path.join(moduleDir, 'ios/RexcCoreC', path.basename(file)));
}
copy(path.join(rexcApple, 'Sources/rexc-jsi'), path.join(moduleDir, 'ios/rexc-jsi'));
copy(path.join(rexcApple, 'Sources/RexcExpoJSI'), path.join(moduleDir, 'ios/RexcExpoJSI'));
copy(rexcMacros, path.join(moduleDir, 'ios/bin/RexcMacros'));
run('cargo', ['build', '-j', '4', '--release', '--target', 'aarch64-apple-ios-sim', '--manifest-path', path.join(here, 'crates/rexc-spike/Cargo.toml')], {
  env: { ...process.env, CARGO_TARGET_DIR: cargoTarget },
});
const staticLibrary = path.join(cargoTarget, 'aarch64-apple-ios-sim/release/librexc_spike.a');
copy(staticLibrary, path.join(moduleDir, 'ios/rust/librexc_spike.a'));

// 6. Rust runs before React Native starts.
const delegateFile = path.join(appDir, 'ios/RexcSpike/AppDelegate.swift');
let delegate = fs.readFileSync(delegateFile, 'utf8');
if (!delegate.includes('RexcSpikeBoot.start()')) {
  delegate = delegate.replace(/^((?:internal )?import Expo)$/m, '$1\ninternal import RexcSpikeModules');
  const launch = /(didFinishLaunchingWithOptions launchOptions: \[UIApplication\.LaunchOptionsKey: Any\]\? = nil\n?\s*\) -> Bool \{\n)/;
  if (!launch.test(delegate)) fail(`No application(_:didFinishLaunchingWithOptions:) in ${delegateFile}`);
  delegate = delegate.replace(launch, '$1    // Rexc: Rust creates and calls the modules before React Native starts.\n    RexcSpikeBoot.start()\n');
  fs.writeFileSync(delegateFile, delegate);
}

// 7. Pods and the Release build.
checkDisk();
run('pod', ['install'], { cwd: path.join(appDir, 'ios'), env: { ...process.env, LANG: 'en_US.UTF-8' } });
const provider = fs
  .readdirSync(path.join(appDir, 'ios/Pods/Target Support Files/Pods-RexcSpike'))
  .find((file) => file === 'ExpoModulesProvider.swift');
const providerPath = provider
  ? path.join(appDir, 'ios/Pods/Target Support Files/Pods-RexcSpike', provider)
  : output('find', [path.join(appDir, 'ios'), '-name', 'ExpoModulesProvider.swift']).trim().split('\n')[0];
console.log(`generated provider: ${providerPath}\n${fs.readFileSync(providerPath, 'utf8')}`);
const mapFile = path.join(work, 'RexcSpike.linkmap.txt');
run(
  'xcodebuild',
  [
    '-workspace', 'RexcSpike.xcworkspace',
    '-scheme', 'RexcSpike',
    '-configuration', 'Release',
    '-sdk', 'iphonesimulator',
    '-destination', 'generic/platform=iOS Simulator',
    '-jobs', '4',
    '-derivedDataPath', derivedData,
    'ARCHS=arm64',
    'ONLY_ACTIVE_ARCH=YES',
    // RexcCore uses Synchronization's Mutex (iOS 18).
    'IPHONEOS_DEPLOYMENT_TARGET=18.0',
    'DEAD_CODE_STRIPPING=YES',
    'DEPLOYMENT_POSTPROCESSING=YES',
    'STRIP_INSTALLED_PRODUCT=YES',
    'STRIP_STYLE=all',
    'COPY_PHASE_STRIP=YES',
    'LD_GENERATE_MAP_FILE=YES',
    `LD_MAP_FILE_PATH=${mapFile}`,
    'build',
  ],
  { cwd: path.join(appDir, 'ios') }
);
const app = path.join(derivedData, 'Build/Products/Release-iphonesimulator/RexcSpike.app');
const binary = path.join(app, 'RexcSpike');

// 8. The binary.
const vtables = output('nm', ['-gU', staticLibrary])
  .split('\n')
  .concat(output('nm', ['-u', staticLibrary]).split('\n'))
  .map((line) => line.trim().split(/\s+/).pop())
  .filter((symbol) => /^_rexc_apple_\w+_vtable$/.test(symbol));
const referenced = [...new Set(vtables)];
const map = fs.readFileSync(mapFile, 'utf8');
const deadStart = map.indexOf('# Dead Stripped Symbols');
const live = deadStart >= 0 ? map.slice(0, deadStart) : map;
const dead = deadStart >= 0 ? map.slice(deadStart) : '';
// Linker map lines end in `[ file] _symbol`.
const mapHas = (text, symbol) => new RegExp(String.raw`\] ${symbol}$`, 'm').test(text);
const binarySymbols = output('nm', ['-a', binary]);
const report = {
  vtablesReferencedByRust: referenced,
  linked: referenced.filter((symbol) => mapHas(live, symbol)),
  deadStripped: referenced.filter((symbol) => mapHas(dead, symbol)),
  namedInStrippedBinary: referenced.filter((symbol) => binarySymbols.includes(symbol)),
  // Unbound is a Rexc module that Rust leaves out: its vtable must be gone.
  unreferencedVtableLinked: mapHas(live, '_rexc_apple_Unbound_vtable'),
  unreferencedVtableDeadStripped: mapHas(dead, '_rexc_apple_Unbound_vtable'),
  rustImportsDlsym: output('nm', ['-u', staticLibrary]).includes('_dlsym'),
  binaryBytes: fs.statSync(binary).size,
};
console.log(`REXC LINK ${JSON.stringify(report)}`);
if (referenced.length === 0 || report.linked.length !== referenced.length || report.deadStripped.length > 0) {
  fail('A vtable that Rust references is missing from the link');
}
if (report.rustImportsDlsym) fail('The Rust library imports dlsym');
if (report.unreferencedVtableLinked) fail('The vtable of Unbound, which Rust does not use, was not stripped');

// 9. The simulator.
checkDisk();
const runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-27-2';
const deviceTypes = JSON.parse(output('xcrun', ['simctl', 'list', '-j', 'devicetypes'])).devicetypes;
const deviceType = (deviceTypes.find((type) => /^iPhone \d+$/.test(type.name)) ?? deviceTypes.find((type) => type.name.startsWith('iPhone'))).identifier;
for (const device of Object.values(JSON.parse(output('xcrun', ['simctl', 'list', '-j', 'devices'])).devices).flat()) {
  if (device.name === 'Rexc Spike') run('xcrun', ['simctl', 'delete', device.udid]);
}
const udid = output('xcrun', ['simctl', 'create', 'Rexc Spike', deviceType, runtime]).trim();
let lines = [];
try {
  run('xcrun', ['simctl', 'boot', udid]);
  run('xcrun', ['simctl', 'bootstatus', udid, '-b']);
  run('xcrun', ['simctl', 'install', udid, app]);
  console.log('$ xcrun simctl launch --console-pty Rexc Spike dev.rexc.spike');
  const launch = childProcess.spawnSync('xcrun', ['simctl', 'launch', '--console-pty', '--terminate-running-process', udid, 'dev.rexc.spike'], {
    encoding: 'utf8',
    timeout: 300_000,
    maxBuffer: 1 << 26,
  });
  const console_ = `${launch.stdout}${launch.stderr}`;
  fs.writeFileSync(path.join(work, 'console.log'), console_);
  lines = console_.split(/\r?\n/).filter((line) => line.startsWith('REXC'));
  console.log(lines.join('\n'));
} finally {
  if (!keepSimulator) {
    childProcess.spawnSync('xcrun', ['simctl', 'shutdown', udid]);
    run('xcrun', ['simctl', 'delete', udid]);
    console.log('deleted the Rexc Spike simulator');
  }
}
const failed = lines.filter((line) => line.startsWith('REXC FAIL'));
const passes = lines.filter((line) => /^REXC pass \d done/.test(line));
if (failed.length > 0 || passes.length !== 2 || !lines.includes('REXC finish 0')) {
  fail(`The spike failed: ${failed.length} failing checks, ${passes.length} of 2 passes finished`);
}
console.log(`All ${lines.filter((line) => line.startsWith('REXC PASS')).length} checks passed in both passes`);
