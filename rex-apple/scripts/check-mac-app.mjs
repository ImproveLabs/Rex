#!/usr/bin/env node
// Builds and runs the app-shaped Mac example (`examples/mac-app`) without Expo, in release:
//
// 1. Builds `rex-apple-scan`, then the Rust staticlib (`examples/mac-app/rust`). Its build script scans both Swift
//    targets of the example and regenerates `src/generated.rs`, so the modules come from the Swift source with no
//    list edited.
// 2. Links the Swift executable (Swift owns `main`) against the staticlib twice:
//    - `default`: `swift build -c release`.
//    - `dead-stripped`: every Swift target built with `-internalize-at-link` (without it, swiftc marks each public
//      symbol `no_dead_strip`, so nothing public is ever stripped) and linked with `-dead_strip`. A copy is then
//      stripped with `strip` (all symbols but the dynamic ones), as an Xcode app build with STRIP_STYLE=all is.
// 3. Runs each binary and checks its output: Rust calls the module of the executable and of the library target
//    (sync calls, a record event, an async call), Swift calls Rust and sees the one instance Rust used.
// 4. Checks the symbols: the staticlib refers to `rex_apple_<Class>_vtable` only for the modules Rust uses; the
//    dead-stripped binary keeps those vtables and drops the unused module's; no binary imports `dlsym`.
//
// With `REX_SWIFT_LANGUAGE_MODE=5` every Swift target of the example builds in Swift 5 mode (`check-swift5.mjs`).
//
// Usage: node scripts/check-mac-app.mjs [--keep]   (--keep leaves the build directories)
import childProcess from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import url from 'node:url';

const rexApple = path.resolve(path.dirname(url.fileURLToPath(import.meta.url)), '..');
const example = path.join(rexApple, 'examples/mac-app');
const keep = process.argv.includes('--keep');
const languageMode = process.env.REX_SWIFT_LANGUAGE_MODE === '5' ? 5 : 6;

function run(command, args, options = {}) {
  const result = childProcess.spawnSync(command, args, { encoding: 'utf8', maxBuffer: 1 << 28, ...options });
  if (result.status !== 0) {
    throw new Error(`${command} ${args.join(' ')} failed (${result.status}):\n${result.stdout}${result.stderr}`);
  }
  return result.stdout;
}

function assert(condition, message) {
  if (!condition) throw new Error(message);
  console.log(`ok: ${message}`);
}

const vtables = (binary) => [...run('nm', [binary]).matchAll(/ [Tt] _rex_apple_(\w+)_vtable$/gm)].map((m) => m[1]).sort();
const importsDlsym = (binary) => /_dlsym\b/.test(run('nm', ['-u', binary]));

// 1. The scanner and the staticlib.
run('swift', ['build', '--product', 'rex-apple-scan'], { cwd: rexApple });
const scanner = path.join(run('swift', ['build', '--show-bin-path'], { cwd: rexApple }).trim(), 'rex-apple-scan');
run('cargo', ['build', '--release'], { cwd: path.join(example, 'rust'), env: { ...process.env, REX_APPLE_SCAN: scanner } });
const staticlib = path.join(example, 'rust/target/release/libmac_app_rust.a');
const generated = fs.readFileSync(path.join(example, 'rust/src/generated.rs'), 'utf8');
assert(
  generated.includes('pub const MODULES: &[&str] = &["AppInfo", "Counter", "Unused"];'),
  'the generated Rust lists the modules of both Swift targets'
);
const referenced = [...run('nm', [staticlib]).matchAll(/ U _rex_apple_(\w+)_vtable$/gm)].map((m) => m[1]).sort();
assert(
  JSON.stringify(referenced) === '["AppInfo","Counter"]',
  `the staticlib refers to the vtables of the modules Rust uses: ${referenced.join(', ')}`
);

// 2 and 3. The two links, and their runs.
const outputs = path.join(example, '.build/check');
fs.rmSync(outputs, { recursive: true, force: true });
fs.mkdirSync(outputs, { recursive: true });
const EXPECTED = [
  `swift: main (Swift ${languageMode} mode)`,
  'rust: AppInfo.name() = rex-mac-app',
  'rust: AppInfo.double(21) = 42',
  'rust: Counter.ticked events = [Tick { value: 2, label: "+2" }, Tick { value: 5, label: "+3" }]',
  'rust: Counter.describe = count=15',
  'rust: Counter.settle (async) = settled at 15',
  'rust: generated MODULES = ["AppInfo", "Counter", "Unused"]',
  'swift: Counter.current() after Rust = 15',
  'swift: Counter instances created = 1',
  'swift: rust multiply(6, 7) = 42',
  'swift: done',
].join('\n');
const LINKS = {
  default: [],
  'dead-stripped': ['-Xswiftc', '-Xfrontend', '-Xswiftc', '-internalize-at-link', '-Xlinker', '-dead_strip'],
};
const binaries = {};
for (const [name, flags] of Object.entries(LINKS)) {
  run('swift', ['build', '-c', 'release', ...flags], { cwd: example });
  const binPath = run('swift', ['build', '-c', 'release', '--show-bin-path', ...flags], { cwd: example }).trim();
  binaries[name] = path.join(outputs, `MacApp-${name}`);
  fs.copyFileSync(path.join(binPath, 'MacApp'), binaries[name]);
}
binaries['dead-stripped+strip'] = path.join(outputs, 'MacApp-dead-stripped+strip');
run('strip', ['-o', binaries['dead-stripped+strip'], binaries['dead-stripped']]);

for (const [name, binary] of Object.entries(binaries)) {
  const output = run(binary, []).trim();
  assert(output === EXPECTED, `${name}: the run printed the expected lines`);
  assert(!importsDlsym(binary), `${name}: imports no dlsym`);
  console.log(`${name}: ${fs.statSync(binary).size} bytes; vtable symbols: ${vtables(binary).join(', ') || 'none'}`);
}
assert(JSON.stringify(vtables(binaries.default)) === '["AppInfo","Counter","Unused"]', 'default: all three vtables stay');
assert(
  JSON.stringify(vtables(binaries['dead-stripped'])) === '["AppInfo","Counter"]',
  "dead-stripped: the used vtables stay, the unused module's is gone"
);
assert(vtables(binaries['dead-stripped+strip']).length === 0, 'strip: no vtable names left, and the run still passed');

if (!keep) {
  fs.rmSync(path.join(example, '.build'), { recursive: true, force: true });
  fs.rmSync(path.join(example, 'rust/target'), { recursive: true, force: true });
}
console.log('The Mac example passed');
