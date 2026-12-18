#!/usr/bin/env node
// Rexc's macros in a consumer that builds in Swift 5 language mode (`.swiftLanguageMode(.v5)`), with RexcCore and the
// macros themselves in Swift 6 mode as SwiftPM builds a dependency:
//
// 1. Builds the fixture library (`Sources/RexcAppleFixture`, every kind of member: sync, async, throwing, records,
//    enums, unions, events, closures, `@MainActor`, buffers) in Swift 5 mode, failing on any warning in its sources.
// 2. Runs every Rust end-to-end test of `rust/rexc-apple-fixture` against that build; `tests/language_mode.rs`
//    checks that the library it called really was built in Swift 5 mode.
// 3. Runs the Mac example (`check-mac-app.mjs`: a Swift executable that owns `main`, a library target, a Rust
//    staticlib) with every target in Swift 5 mode.
//
// Then rebuilds the fixture in Swift 6 mode, so the next ordinary run doesn't start from the Swift 5 build.
//
// Usage: node scripts/check-swift5.mjs
import childProcess from 'node:child_process';
import path from 'node:path';
import url from 'node:url';

const rexcApple = path.resolve(path.dirname(url.fileURLToPath(import.meta.url)), '..');
const rust = path.resolve(rexcApple, '../crates');
const swift5 = { ...process.env, REXC_SWIFT_LANGUAGE_MODE: '5' };

function run(command, args, options = {}) {
  const result = childProcess.spawnSync(command, args, { encoding: 'utf8', maxBuffer: 1 << 28, ...options });
  if (result.error) throw result.error;
  const output = `${result.stdout}${result.stderr}`;
  if (result.status !== 0) throw new Error(`${command} ${args.join(' ')} failed (${result.status}):\n${output}`);
  return output;
}

try {
  // 1. The fixture in Swift 5 mode. The language mode is part of the build settings, so the fixture recompiles.
  const build = run('swift', ['build', '--product', 'RexcAppleFixture', '-v'], { cwd: rexcApple, env: swift5 });
  const fixtureCompile = build.split('\n').filter((line) => line.includes('-module-name RexcAppleFixture '));
  if (!fixtureCompile.some((line) => / -swift-version 5\b/.test(line))) {
    throw new Error(`the fixture didn't compile with -swift-version 5:\n${fixtureCompile.join('\n')}`);
  }
  const warnings = build.split('\n').filter((line) => line.includes('/Sources/RexcAppleFixture/') && / (warning|error): /.test(line));
  if (warnings.length > 0) throw new Error(`the fixture has diagnostics in Swift 5 mode:\n${warnings.join('\n')}`);
  console.log('1. The fixture library builds in Swift 5 mode with no warning in its sources');

  // 2. The Rust end-to-end tests against it. One stream, so each `Running` line precedes its results.
  const output = run('sh', ['-c', 'cargo test -p rexc-apple-fixture 2>&1'], { cwd: rust, env: swift5 });
  // Each binary's section runs to the next `Running` line; `main_actor` (its own harness) prints no `test result`.
  const results = output
    .split(/\n\s*Running /)
    .map((section) => section.match(/^(tests\/\S+)[\s\S]*?test result: (\w+)\. (\d+) passed; (\d+) failed/))
    .filter(Boolean);
  if (!results.some((m) => m[1] === 'tests/language_mode.rs' && m[3] === '1' && m[4] === '0')) {
    throw new Error(`tests/language_mode.rs didn't pass against the Swift 5 build:\n${output}`);
  }
  // `main_actor` has its own harness (its main thread runs the main queue) and prints `N checks passed`.
  const mainActor = output.match(/main_actor: (\d+) checks passed/);
  console.log(
    '2. Rust end-to-end tests against the Swift 5 build: ' +
      results.map((m) => `${m[1]} ${m[3]} passed ${m[4]} failed`).join(', ') +
      (mainActor ? `, tests/main_actor.rs ${mainActor[1]} checks passed` : '')
  );

  // 3. The Mac example, every target in Swift 5 mode.
  const mac = run('node', [path.join(rexcApple, 'scripts/check-mac-app.mjs')], { env: swift5 });
  // Its first expected line is `swift: main (Swift 5 mode)`, printed under `#if swift(>=6)`'s else branch.
  if (!mac.includes('The Mac example passed')) throw new Error(mac);
  console.log('3. The Mac example (executable + library target + Rust staticlib) passes in Swift 5 mode');
} finally {
  run('swift', ['build', '--product', 'RexcAppleFixture'], { cwd: rexcApple });
}
console.log('All Swift 5 checks passed');
