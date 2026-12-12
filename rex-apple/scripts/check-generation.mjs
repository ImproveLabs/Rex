#!/usr/bin/env node
// Checks the generated Rust API end to end, by changing the Swift source and restoring it afterwards:
//
// 1. Acceptance: a new `@RexModule` in a new file, with nothing else edited, is callable from Rust (the build
//    regenerates `src/generated.rs`; `MODULES` and `bind_all()` list it). With `--expo DIR`, also built by
//    `check-expo.mjs DIR`, which registers it with Expo from the generated provider.
// 2. `--check`: with `REX_APPLE_CHECK=1`, a Swift signature that changed without regenerating fails the build.
// 3. Startup drift: a Rust binary built against the old signature, run against a rebuilt Swift library, fails at
//    bind time with an error that names the member. Also for a changed record field (3b), enum raw value (3c) and
//    closure parameter type (3d).
// 4. A record that Rust declares on the command line (`swift-record`) round-trips through a Swift module.
// 5. Types that Rust declares in a file (`src/inventory_types.rs`): with `REX_APPLE_CHECK=1`, a declaration that changed
//    without regenerating its Swift fails the build; without it, the build regenerates the Swift and the bindings,
//    and the Rust test passes against the new field.
// 6. The mocks crate (`rust/rex-apple-mocks`): its checked-in manifest is a fresh scan of the Swift it mocks, and its
//    generated file is current.
//
// Usage: node scripts/check-generation.mjs [--expo build-directory]
import childProcess from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import url from 'node:url';

const rexApple = path.resolve(path.dirname(url.fileURLToPath(import.meta.url)), '..');
const rust = path.resolve(rexApple, '../rust');
const fixture = path.join(rexApple, 'Sources/RexAppleFixture');
const clipboardPath = path.join(fixture, 'Clipboard.swift');
const callbacksPath = path.join(fixture, 'Callbacks.swift');
const generatedPath = path.join(rust, 'rex-apple-fixture/src/generated.rs');
const greeterPath = path.join(fixture, 'Greeter.swift');
const greeterTestPath = path.join(rust, 'rex-apple-fixture/tests/acceptance_greeter.rs');
const posePath = path.join(fixture, 'HandPose.swift');
const poseModulePath = path.join(fixture, 'Poses.swift');
const poseTestPath = path.join(rust, 'rex-apple-fixture/tests/rust_declared_record.rs');
const inventoryTypesPath = path.join(rust, 'rex-apple-fixture/src/inventory_types.rs');
const inventoryTestPath = path.join(rust, 'rex-apple-fixture/tests/rust_types.rs');
const mocks = path.join(rust, 'rex-apple-mocks');
const expoIndex = process.argv.indexOf('--expo');
const expoBuild = expoIndex > 0 ? process.argv[expoIndex + 1] : undefined;

function run(command, args, options = {}) {
  const result = childProcess.spawnSync(command, args, { encoding: 'utf8', ...options });
  if (result.error) throw result.error;
  return { status: result.status, output: `${result.stdout}${result.stderr}` };
}

function must(command, args, options) {
  const result = run(command, args, options);
  if (result.status !== 0) throw new Error(`${command} ${args.join(' ')} failed:\n${result.output}`);
  return result.output;
}

const originals = new Map([clipboardPath, callbacksPath, generatedPath, inventoryTypesPath, inventoryTestPath].map((file) => [file, fs.readFileSync(file, 'utf8')]));
function restore() {
  for (const [file, text] of originals) fs.writeFileSync(file, text);
  fs.rmSync(greeterPath, { force: true });
  fs.rmSync(greeterTestPath, { force: true });
  for (const file of [posePath, poseModulePath, poseTestPath]) fs.rmSync(file, { force: true });
}

try {
  // 1. A new module, in a new file.
  fs.writeFileSync(
    greeterPath,
    `import RexCore

@RexModule
public final class Greeter {
  @Rex func greet(name: String) -> String {
    "Hello, \\(name)"
  }
}
`
  );
  fs.writeFileSync(
    greeterTestPath,
    `use rex_apple_fixture::Greeter;

#[test]
fn a_new_module_file_is_callable_from_rust() {
    assert_eq!(Greeter::get().greet("Rust").unwrap(), "Hello, Rust");
    assert!(rex_apple_fixture::MODULES.contains(&"Greeter"));
    rex_apple_fixture::bind_all().unwrap();
}
`
  );
  let output = must('sh', ['-c', 'cargo test -p rex-apple-fixture --test acceptance_greeter 2>&1'], { cwd: rust });
  if (!/test a_new_module_file_is_callable_from_rust \.\.\. ok/.test(output)) throw new Error(output);
  console.log('1. A new @RexModule file (Greeter.swift), no other edit: Rust calls Greeter::get().greet() — passed');
  if (expoBuild) {
    output = must('node', [path.join(rexApple, 'scripts/check-expo.mjs'), expoBuild]);
    const registered = output.split('\n').filter((line) => line.includes('expo_registration.rs'));
    console.log(`   The Expo build registers it from the generated provider: ${registered.join(' | ') || output}`);
  }
  restore();
  must('cargo', ['build', '-p', 'rex-apple-fixture'], { cwd: rust });

  // 2. A changed signature, not regenerated, with REX_APPLE_CHECK=1.
  const changed = originals.get(clipboardPath).replace('@Rex func add(a: Int, b: Int) -> Int {', '@Rex func add(a: Int, b: Int, c: Int = 0) -> Int {');
  if (changed === originals.get(clipboardPath)) throw new Error('add(a:b:) not found in Clipboard.swift');
  fs.writeFileSync(clipboardPath, changed);
  const checked = run('sh', ['-c', 'cargo build -p rex-apple-fixture 2>&1'], { cwd: rust, env: { ...process.env, REX_APPLE_CHECK: '1' } });
  const reason = checked.output.split('\n').find((line) => line.includes('generated.rs')) ?? '';
  if (checked.status === 0) throw new Error(`REX_APPLE_CHECK=1 accepted a stale generated.rs:\n${checked.output}`);
  console.log(`2. REX_APPLE_CHECK=1 with add(a:b:) changed in Swift: the build fails — ${reason.trim()}`);

  // 3. The Rust test binary of the old signature against the rebuilt Swift library.
  fs.writeFileSync(clipboardPath, originals.get(clipboardPath));
  const built = must('cargo', ['test', '-p', 'rex-apple-fixture', '--test', 'calls', '--no-run', '--message-format=json'], { cwd: rust });
  const binary = built
    .split('\n')
    .filter((line) => line.startsWith('{'))
    .map((line) => JSON.parse(line))
    .find((message) => message.reason === 'compiler-artifact' && message.target?.name === 'calls' && message.executable)?.executable;
  fs.writeFileSync(clipboardPath, changed);
  must('swift', ['build', '--product', 'RexAppleFixture'], { cwd: rexApple });
  const drift = run(binary, ['every_module_binds_at_startup']);
  const message = drift.output.split('\n').find((line) => line.includes("Rex module 'Clipboard'")) ?? '';
  if (drift.status === 0 || !message.includes('add(a:Int,b:Int,c:Int)')) {
    throw new Error(`The stale binary didn't fail at bind time naming the member:\n${drift.output}`);
  }
  console.log(`3. A Rust binary built before the change, against the rebuilt Swift library, fails at bind: ${message.trim()}`);

  // 3b. The same for a changed field of a record that a member uses: the layout is part of the signature.
  const fieldChanged = originals.get(clipboardPath).replace('  var count: Int = 0\n}', '  var count: Int? = 0\n}');
  if (fieldChanged === originals.get(clipboardPath)) throw new Error('ClipboardChange.count not found');
  fs.writeFileSync(clipboardPath, fieldChanged);
  must('swift', ['build', '--product', 'RexAppleFixture'], { cwd: rexApple });
  const fieldDrift = run(binary, ['every_module_binds_at_startup']);
  const fieldMessage = fieldDrift.output.split('\n').find((line) => line.includes("Rex module 'Clipboard'")) ?? '';
  if (fieldDrift.status === 0 || !fieldMessage.includes('record ClipboardChange{text:String,count:Int?}')) {
    throw new Error(`The stale binary didn't fail at bind time naming the changed record:\n${fieldDrift.output}`);
  }
  console.log(`3b. A changed record field fails the same way: ${fieldMessage.trim()}`);

  // 3c. And for a changed raw value of an enum.
  const caseChanged = originals.get(clipboardPath).replace('"rich-text"', '"rich"');
  if (caseChanged === originals.get(clipboardPath)) throw new Error('ClipFormat.rich not found');
  fs.writeFileSync(clipboardPath, caseChanged);
  must('swift', ['build', '--product', 'RexAppleFixture'], { cwd: rexApple });
  const caseDrift = run(binary, ['every_module_binds_at_startup']);
  const caseMessage = caseDrift.output.split('\n').find((line) => line.includes("Rex module 'Clipboard'")) ?? '';
  if (caseDrift.status === 0 || !caseMessage.includes('enum ClipFormat:String{plain|rich}')) {
    throw new Error(`The stale binary didn't fail at bind time naming the changed enum:\n${caseDrift.output}`);
  }
  console.log(`3c. A changed enum raw value fails the same way: ${caseMessage.trim()}`);

  // 3d. And for a changed parameter type of a closure that a member takes: the closure's type is in the signature.
  fs.writeFileSync(clipboardPath, originals.get(clipboardPath));
  const closureChanged = originals
    .get(callbacksPath)
    .replace('with change: (ClipItem, Int) throws -> ClipItem', 'with change: (ClipItem, Int?) throws -> ClipItem');
  if (closureChanged === originals.get(callbacksPath)) throw new Error('Callbacks.adjust not found');
  fs.writeFileSync(callbacksPath, closureChanged);
  must('swift', ['build', '--product', 'RexAppleFixture'], { cwd: rexApple });
  const closureDrift = run(binary, ['every_module_binds_at_startup']);
  const closureMessage = closureDrift.output.split('\n').find((line) => line.includes("Rex module 'Callbacks'")) ?? '';
  if (closureDrift.status === 0 || !closureMessage.includes('adjust(_:ClipItem,with:(ClipItem,Int?) throws->ClipItem)')) {
    throw new Error(`The stale binary didn't fail at bind time naming the member with the changed closure:\n${closureDrift.output}`);
  }
  console.log(`3d. A changed closure parameter type fails the same way: ${closureMessage.trim()}`);
  fs.writeFileSync(callbacksPath, originals.get(callbacksPath));

  // 4. A record that Rust declares: rex-codegen writes its Swift @RexRecord, a module uses it, and Rust
  //    round-trips a value through Swift with the generated API.
  fs.writeFileSync(clipboardPath, originals.get(clipboardPath));
  const swiftRecord = must('cargo', ['run', '-q', '-p', 'rex-codegen', '--', 'swift-record', 'HandPose', 'hand_id:u8', 'pinch_strength:f32', 'joints:Vec<f32>', 'label:Option<String>'], { cwd: rust });
  fs.writeFileSync(posePath, swiftRecord);
  fs.writeFileSync(poseModulePath, `import RexCore

@RexModule
public final class Poses {
  @Rex func mirror(pose: HandPose) -> HandPose {
    var pose = pose
    pose.handId = 1 - pose.handId
    return pose
  }
}
`);
  fs.writeFileSync(poseTestPath, `use rex_apple_fixture::{HandPose, Poses};

#[test]
fn a_rust_declared_record_round_trips_through_swift() {
    let pose = HandPose { hand_id: 0, pinch_strength: 0.75, joints: vec![1.0, 2.5], label: Some("left".into()) };
    assert_eq!(Poses::get().mirror(&pose).unwrap(), HandPose { hand_id: 1, ..pose });
}
`);
  output = must('sh', ['-c', 'cargo test -p rex-apple-fixture --test rust_declared_record 2>&1'], { cwd: rust });
  if (!/a_rust_declared_record_round_trips_through_swift \.\.\. ok/.test(output)) throw new Error(output);
  console.log('4. A Rust-declared record (HandPose: u8, f32, Vec<f32>, Option<String>) → generated Swift @RexRecord → round trip from Rust — passed');

  // 5. A field added to a type that Rust declares.
  const withBin = originals.get(inventoryTypesPath).replace('    pub shelf: i32,\n', '    pub shelf: i32,\n    pub bin: Option<u8>,\n');
  if (withBin === originals.get(inventoryTypesPath)) throw new Error('inventory_types.rs has no Location.shelf');
  fs.writeFileSync(inventoryTypesPath, withBin);
  const stale = run('cargo', ['build', '-p', 'rex-apple-fixture'], { cwd: rust, env: { ...process.env, REX_APPLE_CHECK: '1' } });
  if (stale.status === 0 || !/InventoryTypes\.swift is out of date/.test(stale.output)) {
    throw new Error(`A Rust declaration changed without its Swift didn't fail the build:\n${stale.output}`);
  }
  console.log('5a. REX_APPLE_CHECK=1 with a field added to a Rust-declared record: the build fails — InventoryTypes.swift is out of date');
  fs.writeFileSync(
    inventoryTestPath,
    originals.get(inventoryTestPath).replaceAll('shelf: -1 }', 'shelf: -1, bin: Some(9) }').replaceAll('shelf: 4 }', 'shelf: 4, bin: None }')
  );
  output = must('sh', ['-c', 'cargo test -p rex-apple-fixture --test rust_types 2>&1'], { cwd: rust });
  if (!/rust_declared_types_cross_both_ways \.\.\. ok/.test(output)) throw new Error(output);
  console.log('5b. Without it, the build regenerates the Swift and the bindings, and the new field round-trips through Swift — passed');
  fs.writeFileSync(inventoryTypesPath, originals.get(inventoryTypesPath));
  fs.writeFileSync(inventoryTestPath, originals.get(inventoryTestPath));

  // 6. The mocks crate's manifest and generated file.
  const scan = must(path.join(rexApple, '.build/debug/rex-apple-scan'), [path.join(fixture, 'Shapes.swift'), path.join(fixture, 'MainThread.swift'), path.join(fixture, 'Handles.swift')]);
  if (scan !== fs.readFileSync(path.join(mocks, 'swift.rex.json'), 'utf8')) {
    throw new Error('rust/rex-apple-mocks/swift.rex.json is not a fresh scan of Shapes.swift, MainThread.swift and Handles.swift: scan them again into it');
  }
  must('cargo', ['build'], { cwd: mocks, env: { ...process.env, REX_CHECK: '1' } });
  console.log('6. rust/rex-apple-mocks: its manifest is a fresh scan of the Swift it mocks, and its generated file is current — passed');
} finally {
  restore();
  must('swift', ['build', '--product', 'RexAppleFixture'], { cwd: rexApple });
  must('cargo', ['build', '-p', 'rex-apple-fixture'], { cwd: rust });
}
console.log('All generation checks passed');
