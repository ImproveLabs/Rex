#!/usr/bin/env node
// Compiles RexcCore with RexcExpoJSI (canImport(ExpoModulesCore) && canImport(RexcExpoJSI)) on macOS
// and runs the real Hermes test suite covering RustCounter, errors, drift, Swift/Rust collision,
// enumeration, Host::post, Host::report, and reload across two Hermes runtimes.
//
// Usage: node rexc-apple/scripts/check-rust-modules.mjs [build-directory]
import childProcess from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import url from 'node:url';

const scriptDir = path.dirname(url.fileURLToPath(import.meta.url));
const rexcApple = path.resolve(scriptDir, '..');
const repo = path.resolve(rexcApple, '..');
const expo = path.join(repo, 'repos.gen/expo-modules-macros');
const testDir = path.join(scriptDir, 'check-rust-modules');

const customBuild = process.argv[2];
if (!customBuild) fs.mkdirSync(path.join(rexcApple, '.build'), { recursive: true });
const buildRoot = path.resolve(customBuild ?? fs.mkdtempSync(path.join(rexcApple, '.build/check-rust-modules-')));
const cleanup = !customBuild;

function fail(message) {
  console.error(message);
  process.exit(1);
}

function run(command, args, options = {}) {
  const result = childProcess.spawnSync(command, args, { encoding: 'utf8', maxBuffer: 1 << 28, ...options });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    throw new Error(`${command} ${args.join(' ')} failed:\n${result.stdout}${result.stderr}`);
  }
  return `${result.stdout}${result.stderr}`;
}

try {
  const hermesJsiDir = path.join(repo, 'repos.gen/expo-modules-v2-android/api/build/hermes-env-jsi');
  const hermesLibsDir = path.join(repo, 'repos.gen/expo-modules-v2-android/api/build/hermes-env-libs');
  const hermesVmInclude = path.join(repo, 'crates/rexc-js-tests/target/desktop/prefab/modules/hermesvm/include');
  const hermesc = path.join(repo, 'crates/rexc-js-tests/target/package/hermesc/osx-bin/hermesc');
  if (!fs.existsSync(hermesJsiDir) || !fs.existsSync(path.join(hermesLibsDir, 'libhermes-test-env.dylib'))) {
    fail('Missing unpacked Hermes test env in repos.gen/expo-modules-v2-android/api/build (run ./gradlew :api:unpackHermesEnvJsi :api:unpackHermesEnvLibs)');
  }
  if (!fs.existsSync(path.join(hermesVmInclude, 'hermes/hermes.h'))) {
    fail('Missing hermesvm headers in crates/rexc-js-tests/target/desktop/prefab/modules/hermesvm/include');
  }
  if (!fs.existsSync(hermesc)) {
    fail('Missing hermesc binary in crates/rexc-js-tests/target/package/hermesc/osx-bin/hermesc');
  }

  fs.mkdirSync(buildRoot, { recursive: true });

  // 1. Build the test Rust staticlib with RustCounter + HostProbe + Colliding.
  const rustTarget = path.join(buildRoot, 'cargo');
  run('cargo', ['build', '-j', '4', '--manifest-path', path.join(testDir, 'crates/rexc-apple-rust-modules-test/Cargo.toml')], {
    env: { ...process.env, CARGO_TARGET_DIR: rustTarget },
  });
  const rustStaticLib = path.join(rustTarget, 'debug/librexc_apple_rust_modules_test.a');

  // 2. Build macro plugins needed to compile stand-in ExpoModulesCore + RexcCore.
  run('swift', ['build', '-j', '4', '--product', 'ExpoModulesMacrosTool'], { cwd: expo });
  run('swift', ['build', '-j', '4', '--target', 'RexcCore'], { cwd: rexcApple });

  // 3. Compile stand-in ExpoModulesCore with _RexcRustModulesProviding / _RexcRustModulesRuntime.
  let core = fs.readFileSync(path.join(expo, 'scripts/check-compile/Core.swift'), 'utf8');
  const patch = (from, to) => {
    if (!core.includes(from)) throw new Error(`Stand-in Core.swift changed: missing ${JSON.stringify(from)}`);
    core = core.replace(from, to);
  };
  patch(
    'public actor JavaScriptActor: GlobalActor {\n  public static let shared = JavaScriptActor()\n',
    `public actor JavaScriptActor: GlobalActor {
  public static let shared = JavaScriptActor()
  public nonisolated var unownedExecutor: UnownedSerialExecutor { InlineExecutor.shared.asUnownedSerialExecutor() }
`
  );
  core += `
final class InlineExecutor: SerialExecutor {
  static let shared = InlineExecutor()
  func enqueue(_ job: consuming ExecutorJob) { job.runSynchronously(on: asUnownedSerialExecutor()) }
  func checkIsolated() {}
}
`;
  patch(
    '  weak var emitter: (any EventEmitter)?\n',
    `  weak var emitter: (any EventEmitter)?
  public var _listening: (@Sendable (_ event: String, _ isListening: Bool) -> Bool)?
  public var _boundHooks: ((_ event: String, _ isListening: Bool) -> Void)?
  public func _runListeningHooks(event: String, isListening: Bool) -> Bool {
    guard let hooks = _boundHooks else { return false }
    hooks(event, isListening)
    return true
  }
`
  );
  patch(
    '  func definition() -> ModuleDefinition\n',
    '  func definition() -> ModuleDefinition\n  func didStartListening(event: String)\n  func didStopListening(event: String)\n'
  );
  patch(
    '  public func definition() -> ModuleDefinition {\n    return ModuleDefinition()\n  }\n',
    '  public func definition() -> ModuleDefinition {\n    return ModuleDefinition()\n  }\n  public func didStartListening(event: String) {}\n  public func didStopListening(event: String) {}\n'
  );
  patch(
    '    _eventDispatcher.emitter = self\n  }\n',
    '    _eventDispatcher.emitter = self\n  }\n\n  open func didStartListening(event: String) {}\n  open func didStopListening(event: String) {}\n'
  );
  patch(
    "  public required init(appContext: AppContext) {\n    self.appContext = appContext\n    _eventDispatcher.emitter = self\n  }\n",
    `  public required init(appContext: AppContext) {
    self.appContext = appContext
    _eventDispatcher.emitter = self
  }
  public init(_detached: Void) {
    _eventDispatcher.emitter = self
  }
  public func _attach(appContext: AppContext) {
    self.appContext = appContext
  }
`
  );
  patch(
    "  _ = type._viewTypes\n  return type.init(appContext: appContext)\n",
    `  _ = type._viewTypes
  if let shared = type as? any _SharedInstanceModule.Type {
    return shared._sharedInstance(attachingTo: appContext) as! M
  }
  return type.init(appContext: appContext)
`
  );
  core += `
public protocol _SharedInstanceModule: AnyModule {
  static func _sharedInstance(attachingTo appContext: AppContext) -> AnyModule
}
@objc(_RexcRustModulesProviding)
public protocol _RexcRustModulesProviding: NSObjectProtocol {
  @objc(createRuntimeForPointer:scheduler:scheduleFn:reportErrorFn:errorMessage:)
  static func createRuntime(
    forPointer runtimePointer: UnsafeMutableRawPointer,
    scheduler: AnyObject?,
    scheduleFn: UnsafeRawPointer?,
    reportErrorFn: UnsafeRawPointer?,
    errorMessage: AutoreleasingUnsafeMutablePointer<NSString?>
  ) -> _RexcRustModulesRuntime?

  @objc(hasModuleNamed:)
  static func hasModule(named name: String) -> Bool

  @objc(getModuleNames)
  static func getModuleNames() -> [String]
}

@objc(_RexcRustModulesRuntime)
public protocol _RexcRustModulesRuntime: NSObjectProtocol, Sendable {
  @objc(materializeModuleNamed:intoObjectPointer:errorMessage:)
  func materializeModule(
    named name: String,
    intoObjectPointer objectPointer: UnsafeMutableRawPointer,
    errorMessage: AutoreleasingUnsafeMutablePointer<NSString?>
  ) -> Bool

  @objc func close()
}
`;
  const withoutExpo = fs.readFileSync(path.join(rexcApple, 'Sources/RexcCore/RexcWithoutExpo.swift'), 'utf8');
  const start = withoutExpo.indexOf("/// Expo's `CodedError`");
  const end = withoutExpo.lastIndexOf('#endif');
  core += '\n' + withoutExpo.slice(start, end);
  core += fs.readFileSync(path.join(rexcApple, 'scripts/check-expo/StandInAdditions.swift'), 'utf8');

  const plugins = [
    '-load-plugin-executable',
    `${expo}/.build/debug/ExpoModulesMacrosTool#ExpoModulesMacros`,
    '-load-plugin-executable',
    `${rexcApple}/.build/debug/RexcMacros#RexcMacros`,
  ];
  const UPCOMING_FEATURES = [
    '-enable-upcoming-feature',
    'NonisolatedNonsendingByDefault',
    '-enable-upcoming-feature',
    'InferIsolatedConformances',
  ];

  fs.writeFileSync(path.join(buildRoot, 'ExpoModulesCore.swift'), core);
  const libraryFlags = (name) => [
    '-emit-library',
    '-emit-module',
    '-module-name',
    name,
    '-emit-module-path',
    path.join(buildRoot, `${name}.swiftmodule`),
    '-o',
    path.join(buildRoot, `lib${name}.dylib`),
    '-Xlinker',
    '-install_name',
    '-Xlinker',
    `@rpath/lib${name}.dylib`,
  ];
  const swiftc = run('xcrun', ['-f', 'swiftc']).trim();
  const sdkPath = run('xcrun', ['--show-sdk-path']).trim();
  const swiftBase = ['-sdk', sdkPath, '-parse-as-library', ...plugins, ...UPCOMING_FEATURES, '-I', buildRoot, '-L', buildRoot];
  run(swiftc, ['-swift-version', '6', ...swiftBase, ...libraryFlags('ExpoModulesCore'), path.join(buildRoot, 'ExpoModulesCore.swift')]);

  // 4. Compile C++ JSI bridge + HermesHarness + RexcCoreC.
  const rexcJsiDir = path.join(rexcApple, 'Sources/rexc-jsi');
  const rexcExpoJsiDir = path.join(rexcApple, 'Sources/RexcExpoJSI');
  const rexcCoreCxxObjects = [];
  const compileCxx = (src, extraIncludes = []) => {
    const obj = path.join(buildRoot, `${path.basename(src)}.o`);
    if (fs.existsSync(obj) && fs.statSync(obj).mtimeMs >= fs.statSync(src).mtimeMs) {
      return obj;
    }
    run('clang++', [
      '-std=c++20',
      '-O2',
      '-c',
      '-I', rexcJsiDir,
      '-I', path.join(rexcExpoJsiDir, 'include'),
      '-I', hermesJsiDir,
      '-I', hermesVmInclude,
      ...extraIncludes,
      src,
      '-o', obj,
    ]);
    return obj;
  };
  for (const file of fs.readdirSync(rexcJsiDir)) {
    if (file.endsWith('.cpp')) rexcCoreCxxObjects.push(compileCxx(path.join(rexcJsiDir, file)));
  }
  for (const file of fs.readdirSync(rexcExpoJsiDir)) {
    if (file.endsWith('.cpp')) rexcCoreCxxObjects.push(compileCxx(path.join(rexcExpoJsiDir, file)));
  }
  const harnessObj = compileCxx(path.join(testDir, 'HermesHarness.cpp'), ['-I', path.join(testDir, 'include')]);

  const buffersObj = path.join(buildRoot, 'rexc_buffers.o');
  run('clang', [
    '-c', '-O2',
    '-I', path.join(rexcApple, 'Sources/RexcCoreC/include'),
    path.join(rexcApple, 'Sources/RexcCoreC/rexc_buffers.c'),
    '-o', buffersObj,
  ]);

  // 5. Compile RexcCore with BOTH ExpoModulesCore and RexcExpoJSI present!
  fs.writeFileSync(
    path.join(buildRoot, 'rexc_core_c.modulemap'),
    `module RexcCoreC {\n  header "${path.join(rexcApple, 'Sources/RexcCoreC/include/rexc_apple.h')}"\n  header "${path.join(rexcApple, 'Sources/RexcCoreC/include/rexc_buffers.h')}"\n  export *\n}\n`
  );
  const cModuleFlags = [
    '-Xcc', `-fmodule-map-file=${path.join(buildRoot, 'rexc_core_c.modulemap')}`,
    '-Xcc', `-fmodule-map-file=${path.join(testDir, 'include/module.modulemap')}`,
  ];
  const rexcCoreSources = fs
    .readdirSync(path.join(rexcApple, 'Sources/RexcCore'))
    .filter((f) => f.endsWith('.swift'))
    .map((f) => path.join(rexcApple, 'Sources/RexcCore', f));

  run(swiftc, [
    '-swift-version', '6',
    '-DREXC_EXPO_JSI',
    ...swiftBase,
    ...cModuleFlags,
    ...libraryFlags('RexcCore'),
    '-lExpoModulesCore',
    ...rexcCoreSources,
    buffersObj,
    ...rexcCoreCxxObjects,
    '-L', hermesLibsDir,
    '-lhermes-test-env',
    '-lc++',
  ]);

  // 6. Compile JS bundles to Hermes bytecode.
  const compileHbc = (name) => {
    const jsOut = path.join(buildRoot, `${name}.js`);
    const hbcOut = path.join(buildRoot, `${name}.hbc`);
    run('bun', ['build', path.join(testDir, `${name}.ts`), '--target=browser', '--outfile', jsOut]);
    run(hermesc, ['-O', '-emit-binary', '-out', hbcOut, jsOut]);
    return hbcOut;
  };
  const testHbc = compileHbc('test');
  const driftHbc = compileHbc('drift');

  // 7. Compile and run TestDriver executable!
  const exe = path.join(buildRoot, 'check-rust-modules');
  run(swiftc, [
    '-swift-version', '6',
    '-sdk', sdkPath,
    '-parse-as-library',
    ...cModuleFlags,
    '-I', buildRoot,
    '-L', buildRoot,
    '-lExpoModulesCore',
    '-lRexcCore',
    harnessObj,
    rustStaticLib,
    '-L', hermesLibsDir,
    '-lhermes-test-env',
    '-lc++',
    '-Xlinker', '-dead_strip',
    '-Xlinker', '-rpath', '-Xlinker', buildRoot,
    '-Xlinker', '-rpath', '-Xlinker', hermesLibsDir,
    path.join(testDir, 'TestDriver.swift'),
    '-o', exe,
  ]);
  const output = run(exe, [testHbc, driftHbc]);
  process.stdout.write(output);
} finally {
  if (cleanup) {
    fs.rmSync(buildRoot, { recursive: true, force: true });
  }
}
