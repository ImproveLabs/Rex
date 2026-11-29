#!/usr/bin/env node
'use strict';

// Unified verification command for developers and agents:
// 1. FoundationEssentials portability lint (`scripts/check-portability.js`)
// 2. Swift format lint (`scripts/swift-format.js --lint`)
// 3. `swift build`
// 4. `swift test`
// 5. Compile-check macro expansions on macOS (`scripts/check-compile.js`, skipped with `--skip-compile`)
// 6. TypeScript wrapper typecheck (`tsc --noEmit`) and build + tests (`tsc && node --test "tests/**/*.test.js"`)
// 7. End-to-end scanner wrapper check against the freshly built debug binary (`scripts/check-scan.js --binary`)
//
// Usage: node scripts/check.js [--skip-compile]

const childProcess = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const repoRoot = path.resolve(__dirname, '..');

function run(label, command, args) {
  console.log(`\n==> ${label}`);
  const result = childProcess.spawnSync(command, args, {
    cwd: repoRoot,
    stdio: 'inherit',
  });
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    throw new Error(`${label} failed with exit code ${result.status ?? 1}`);
  }
}

function debugBinaryPath() {
  const result = childProcess.spawnSync('swift', ['build', '--show-bin-path'], {
    cwd: repoRoot,
    encoding: 'utf8',
  });
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    throw new Error(`\`swift build --show-bin-path\` failed:\n${result.stderr}`);
  }
  const binDir = result.stdout.trim();
  const name = process.platform === 'win32' ? 'ExpoModulesMacrosTool.exe' : 'ExpoModulesMacrosTool';
  return path.join(binDir, name);
}

function main() {
  const args = process.argv.slice(2);
  let skipCompile = false;
  for (const arg of args) {
    if (arg === '--skip-compile') {
      skipCompile = true;
    } else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }

  const node = process.execPath;
  const tsc = require.resolve('typescript/bin/tsc', { paths: [repoRoot] });

  run('Portability lint', node, [path.join(__dirname, 'check-portability.js')]);
  run('Swift format lint', node, [path.join(__dirname, 'swift-format.js'), '--lint']);
  run('Swift build', 'swift', ['build']);
  run('Swift tests', 'swift', ['test']);

  const debugBinary = debugBinaryPath();
  if (process.platform === 'darwin' && !skipCompile) {
    run('Compile-check macro expansions', node, [path.join(__dirname, 'check-compile.js'), debugBinary]);
  }

  run('TypeScript typecheck', node, [tsc, '-p', 'tsconfig.json', '--noEmit']);
  run('TypeScript build', node, [tsc, '-p', 'tsconfig.json']);
  fs.chmodSync(path.join(repoRoot, 'build', 'cli.js'), 0o755);
  run('Wrapper tests', node, ['--test', 'tests/**/*.test.js']);
  run('Scanner wrapper integration check', node, [
    path.join(__dirname, 'check-scan.js'),
    '.',
    '--binary',
    debugBinary,
  ]);

  console.log('\nAll checks passed.');
}

try {
  main();
} catch (error) {
  console.error(`\nCheck failed: ${error.message}`);
  process.exit(1);
}
