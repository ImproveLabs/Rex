#!/usr/bin/env node
// Compiles RexCore with RexExpoJSI (canImport(ExpoModulesCore) && canImport(RexExpoJSI)) on macOS
// and runs the real Hermes test suite covering RustCounter, errors, drift, Swift/Rust collision,
// enumeration, Host::post, Host::report, and reload across two Hermes runtimes.
//
// Usage: node rex-apple/scripts/check-rust-modules.mjs [build-directory]
import childProcess from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import url from 'node:url';

const scriptDir = path.dirname(url.fileURLToPath(import.meta.url));
const rexApple = path.resolve(scriptDir, '..');
const repo = path.resolve(rexApple, '..');
const expo = path.join(repo, 'repos.gen/expo-modules-macros');
const testDir = path.join(scriptDir, 'check-rust-modules');

const customBuild = process.argv[2];
if (!customBuild) fs.mkdirSync(path.join(rexApple, '.build'), { recursive: true });
const buildRoot = path.resolve(customBuild ?? fs.mkdtempSync(path.join(rexApple, '.build/check-rust-modules-')));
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
  const hermesVmInclude = path.join(repo, 'crates/rex-js-tests/target/desktop/prefab/modules/hermesvm/include');
  const hermesc = path.join(repo, 'crates/rex-js-tests/target/package/hermesc/osx-bin/hermesc');
  if (!fs.existsSync(hermesJsiDir) || !fs.existsSync(path.join(hermesLibsDir, 'libhermes-test-env.dylib'))) {
    fail('Missing unpacked Hermes test env in repos.gen/expo-modules-v2-android/api/build (run ./gradlew :api:unpackHermesEnvJsi :api:unpackHermesEnvLibs)');
  }
  if (!fs.existsSync(path.join(hermesVmInclude, 'hermes/hermes.h'))) {
    fail('Missing hermesvm headers in crates/rex-js-tests/target/desktop/prefab/modules/hermesvm/include');
  }
  if (!fs.existsSync(hermesc)) {
    fail('Missing hermesc binary in crates/rex-js-tests/target/package/hermesc/osx-bin/hermesc');
  }

  fs.mkdirSync(buildRoot, { recursive: true });

  // 1. Build the test Rust staticlib with RustCounter + HostProbe + Colliding.
  const rustTarget = path.join(buildRoot, 'cargo');
  run('cargo', ['build', '-j', '4', '--manifest-path', path.join(testDir, 'crates/rex-apple-rust-modules-test/Cargo.toml')], {
    env: { ...process.env, CARGO_TARGET_DIR: rustTarget },
  });
  const rustStaticLib = path.join(rustTarget, 'debug/librex_apple_rust_modules_test.a');

  // 2. Build macro plugins needed to compile stand-in ExpoModulesCore + RexCore.
  run('swift', ['build', '-j', '4', '--product', 'ExpoModulesMacrosTool'], { cwd: expo });
  run('swift', ['build', '-j', '4', '--target', 'RexCore'], { cwd: rexApple });

  // 3. Compile stand-in ExpoModulesCore with _RexRustModulesProviding / _RexRustModulesRuntime.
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
@objc(_RexRustModulesProviding)
public protocol _RexRustModulesProviding: NSObjectProtocol {
  @objc(createRuntimeForPointer:scheduler:scheduleFn:reportErrorFn:errorMessage:)
  static func createRuntime(
    forPointer runtimePointer: UnsafeMutableRawPointer,
    scheduler: AnyObject?,
    scheduleFn: UnsafeRawPointer?,
    reportErrorFn: UnsafeRawPointer?,
    errorMessage: AutoreleasingUnsafeMutablePointer<NSString?>
  ) -> _RexRustModulesRuntime?

  @objc(hasModuleNamed:)
  static func hasModule(named name: String) -> Bool

  @objc(getModuleNames)
  static func getModuleNames() -> [String]
}

@objc(_RexRustModulesRuntime)
public protocol _RexRustModulesRuntime: NSObjectProtocol, Sendable {
  @objc(materializeModuleNamed:intoObjectPointer:errorMessage:)
  func materializeModule(
    named name: String,
    intoObjectPointer objectPointer: UnsafeMutableRawPointer,
    errorMessage: AutoreleasingUnsafeMutablePointer<NSString?>
  ) -> Bool

  @objc func close()
}
`;
  const withoutExpo = fs.readFileSync(path.join(rexApple, 'Sources/RexCore/RexWithoutExpo.swift'), 'utf8');
  const start = withoutExpo.indexOf("/// Expo's `CodedError`");
  const end = withoutExpo.lastIndexOf('#endif');
  core += '\n' + withoutExpo.slice(start, end);
  core += fs.readFileSync(path.join(rexApple, 'scripts/check-expo/StandInAdditions.swift'), 'utf8');

  const plugins = [
    '-load-plugin-executable',
    `${expo}/.build/debug/ExpoModulesMacrosTool#ExpoModulesMacros`,
    '-load-plugin-executable',
    `${rexApple}/.build/debug/RexMacros#RexMacros`,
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

  // 4. Compile C++ JSI bridge + HermesHarness + RexCoreC.
  const rexJsiDir = path.join(rexApple, 'Sources/rex-jsi');
  const rexExpoJsiDir = path.join(rexApple, 'Sources/RexExpoJSI');
  const rexCoreCxxObjects = [];
  const compileCxx = (src, extraIncludes = []) => {
    const obj = path.join(buildRoot, `${path.basename(src)}.o`);
    if (fs.existsSync(obj) && fs.statSync(obj).mtimeMs >= fs.statSync(src).mtimeMs) {
      return obj;
    }
    run('clang++', [
      '-std=c++20',
      '-O2',
      '-c',
      '-I', rexJsiDir,
      '-I', path.join(rexExpoJsiDir, 'include'),
      '-I', hermesJsiDir,
      '-I', hermesVmInclude,
      ...extraIncludes,
      src,
      '-o', obj,
    ]);
    return obj;
  };
  for (const file of fs.readdirSync(rexJsiDir)) {
    if (file.endsWith('.cpp')) rexCoreCxxObjects.push(compileCxx(path.join(rexJsiDir, file)));
  }
  for (const file of fs.readdirSync(rexExpoJsiDir)) {
    if (file.endsWith('.cpp')) rexCoreCxxObjects.push(compileCxx(path.join(rexExpoJsiDir, file)));
  }
  const harnessObj = compileCxx(path.join(testDir, 'HermesHarness.cpp'), ['-I', path.join(testDir, 'include')]);

  const buffersObj = path.join(buildRoot, 'rex_buffers.o');
  run('clang', [
    '-c', '-O2',
    '-I', path.join(rexApple, 'Sources/RexCoreC/include'),
    path.join(rexApple, 'Sources/RexCoreC/rex_buffers.c'),
    '-o', buffersObj,
  ]);

  // 5. Compile RexCore with BOTH ExpoModulesCore and RexExpoJSI present!
  fs.writeFileSync(
    path.join(buildRoot, 'rex_core_c.modulemap'),
    `module RexCoreC {\n  header "${path.join(rexApple, 'Sources/RexCoreC/include/rex_apple.h')}"\n  header "${path.join(rexApple, 'Sources/RexCoreC/include/rex_buffers.h')}"\n  export *\n}\n`
  );
  const cModuleFlags = [
    '-Xcc', `-fmodule-map-file=${path.join(buildRoot, 'rex_core_c.modulemap')}`,
    '-Xcc', `-fmodule-map-file=${path.join(testDir, 'include/module.modulemap')}`,
  ];
  const rexCoreSources = fs
    .readdirSync(path.join(rexApple, 'Sources/RexCore'))
    .filter((f) => f.endsWith('.swift'))
    .map((f) => path.join(rexApple, 'Sources/RexCore', f));

  run(swiftc, [
    '-swift-version', '6',
    '-DREX_EXPO_JSI',
    ...swiftBase,
    ...cModuleFlags,
    ...libraryFlags('RexCore'),
    '-lExpoModulesCore',
    ...rexCoreSources,
    buffersObj,
    ...rexCoreCxxObjects,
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
    '-lRexCore',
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
