'use strict';

const assert = require('node:assert/strict');
const childProcess = require('node:child_process');
const fs = require('node:fs');
const Module = require('node:module');
const os = require('node:os');
const path = require('node:path');
const { describe, it, mock } = require('node:test');

const wrapper = require('../build');

const repoRoot = path.resolve(__dirname, '..');

function withPlatform(t, platform, arch) {
  const platformDescriptor = Object.getOwnPropertyDescriptor(process, 'platform');
  const archDescriptor = Object.getOwnPropertyDescriptor(process, 'arch');
  Object.defineProperty(process, 'platform', { value: platform, configurable: true });
  Object.defineProperty(process, 'arch', { value: arch, configurable: true });
  t.after(() => {
    Object.defineProperty(process, 'platform', platformDescriptor);
    Object.defineProperty(process, 'arch', archDescriptor);
  });
}

function mockExecFile(t, handler) {
  const calls = [];
  const fn = mock.method(childProcess, 'execFile', (file, args, options, callback) => {
    let stdinEnded = false;
    const call = { file, args, options, stdinEnded: false };
    calls.push(call);
    queueMicrotask(() => {
      call.stdinEnded = stdinEnded;
      handler(call, callback);
    });
    return {
      stdin: {
        end() {
          stdinEnded = true;
        },
      },
    };
  });
  t.after(() => fn.mock.restore());
  return calls;
}

function mockResolveFilename(t, impl) {
  const original = Module._resolveFilename;
  const fn = mock.method(Module, '_resolveFilename', function (request, parent, isMain, options) {
    return impl(request, () => original.call(this, request, parent, isMain, options));
  });
  t.after(() => fn.mock.restore());
}

function makePackagesPayload(schemaVersion = wrapper.SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION) {
  return {
    schemaVersion,
    modules: [],
    sharedObjects: [],
    classes: [],
    views: [],
    warnings: [],
    stats: { filesScanned: 0, filesParsed: 0, durationMs: 1 },
  };
}

function makeExportsPayload(schemaVersion = wrapper.SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION) {
  return {
    schemaVersion,
    exports: {
      modules: [],
      sharedObjects: [],
      classes: [],
      records: [],
      enums: [],
      unions: [],
      views: [],
    },
    stats: { filesScanned: 0, filesParsed: 0, durationMs: 1 },
  };
}

function makeExpandPayload(schemaVersion = wrapper.SUPPORTED_EXPAND_SCHEMA_VERSION) {
  return {
    schemaVersion,
    files: [],
  };
}

function makeFixPayload(schemaVersion = wrapper.SUPPORTED_FIX_SCHEMA_VERSION) {
  return {
    schemaVersion,
    dryRun: false,
    files: [],
  };
}

describe('input validation', () => {
  it('rejects empty paths with TypeError for every entry point', async () => {
    await assert.rejects(() => wrapper.scanPackages([]), {
      name: 'TypeError',
      message: 'scanPackages requires at least one path',
    });
    await assert.rejects(() => wrapper.scanModules([]), {
      name: 'TypeError',
      message: 'scanPackages requires at least one path',
    });
    await assert.rejects(() => wrapper.scanExports([]), {
      name: 'TypeError',
      message: 'scanExports requires at least one path',
    });
    await assert.rejects(() => wrapper.expandMacros([]), {
      name: 'TypeError',
      message: 'expandMacros requires at least one path',
    });
    await assert.rejects(() => wrapper.fixMacros([]), {
      name: 'TypeError',
      message: 'fixMacros requires at least one path',
    });
  });

  it('keeps scanModules and SUPPORTED_SCAN_MODULES_SCHEMA_VERSION as aliases', () => {
    assert.equal(wrapper.scanModules, wrapper.scanPackages);
    assert.equal(
      wrapper.SUPPORTED_SCAN_MODULES_SCHEMA_VERSION,
      wrapper.SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION
    );
  });
});

describe('flag forwarding and -- separator', () => {
  it('forwards scanPackages options and separates paths with --', async (t) => {
    const payload = makePackagesPayload();
    const calls = mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(payload), '');
    });

    const result = await wrapper.scanPackages(['--help', '-h', '--define', '--'], {
      defines: ['DEBUG', '--help'],
      binaryPath: '/custom/ExpoModulesMacros',
      timeout: 5000,
    });

    assert.deepEqual(result, payload);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].file, '/custom/ExpoModulesMacros');
    assert.deepEqual(calls[0].args, [
      'scan-packages',
      '--define',
      'DEBUG',
      '--define',
      '--help',
      '--',
      '--help',
      '-h',
      '--define',
      '--',
    ]);
    assert.deepEqual(calls[0].options, {
      maxBuffer: 64 * 1024 * 1024,
      encoding: 'utf8',
      timeout: 5000,
    });
    assert.equal(calls[0].stdinEnded, true);
  });

  it('forwards scanExports paths after --', async (t) => {
    const payload = makeExportsPayload();
    const calls = mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(payload), '');
    });

    const result = await wrapper.scanExports(['-h', '--help', '/tmp/pkg'], {
      binaryPath: '/custom/ExpoModulesMacros',
    });

    assert.deepEqual(result, payload);
    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].args, ['scan-exports', '--', '-h', '--help', '/tmp/pkg']);
    assert.equal(calls[0].options.timeout, 0);
    assert.equal(calls[0].stdinEnded, true);
  });

  it('forwards expandMacros symbols, diagnosticsOnly, and paths after --', async (t) => {
    const payload = makeExpandPayload();
    const calls = mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(payload), '');
    });

    const result = await wrapper.expandMacros(['-weird.swift', '--help'], {
      symbols: ['MyModule', 'MyModule.greet'],
      diagnosticsOnly: true,
      binaryPath: '/custom/ExpoModulesMacros',
    });

    assert.deepEqual(result, payload);
    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].args, [
      'expand',
      '--json',
      '--symbol',
      'MyModule',
      '--symbol',
      'MyModule.greet',
      '--diagnostics-only',
      '--',
      '-weird.swift',
      '--help',
    ]);
    assert.equal(calls[0].stdinEnded, true);
  });

  it('omits --diagnostics-only when diagnosticsOnly is false or omitted', async (t) => {
    const payload = makeExpandPayload();
    const calls = mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(payload), '');
    });

    await wrapper.expandMacros(['File.swift'], {
      diagnosticsOnly: false,
      binaryPath: '/custom/ExpoModulesMacros',
    });

    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].args, ['expand', '--json', '--', 'File.swift']);
  });

  it('forwards fixMacros symbols, dryRun, onlyErrors, and paths after --', async (t) => {
    const payload = makeFixPayload();
    const calls = mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(payload), '');
    });

    const result = await wrapper.fixMacros(['-weird.swift', '--help'], {
      symbols: ['MyModule.load'],
      dryRun: true,
      onlyErrors: true,
      binaryPath: '/custom/ExpoModulesMacros',
      timeout: 3000,
    });

    assert.deepEqual(result, payload);
    assert.equal(calls.length, 1);
    assert.deepEqual(calls[0].args, [
      'fix',
      '--json',
      '--symbol',
      'MyModule.load',
      '--dry-run',
      '--only-errors',
      '--',
      '-weird.swift',
      '--help',
    ]);
    assert.equal(calls[0].options.timeout, 3000);
    assert.equal(calls[0].stdinEnded, true);
  });
});

describe('ScannerError handling', () => {
  it('throws ScannerError on real ENOENT when the binary does not exist', async () => {
    const missing = path.join(os.tmpdir(), `expo-modules-macros-missing-${process.pid}-${Date.now()}`);
    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: missing }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.name, 'ScannerError');
        assert.equal(error.exitCode, null);
        assert.ok(error.message.includes(missing));
        return true;
      }
    );
  });

  it('formats ENOENT messages for darwin, linux, win32, and unsupported platforms', async (t) => {
    const cases = [
      {
        platform: 'darwin',
        arch: 'arm64',
        binaryPath: '/missing/apple/ExpoModulesMacros',
        expectedSubstrings: ['/missing/apple/ExpoModulesMacros', 'pnpm run build'],
      },
      {
        platform: 'linux',
        arch: 'x64',
        binaryPath: '/missing/linux/ExpoModulesMacros',
        expectedSubstrings: [
          '/missing/linux/ExpoModulesMacros',
          '@expo/modules-macros-linux-x64',
          'Linux x64 and arm64 with glibc',
          '--omit=optional',
          'pnpm run build',
        ],
      },
      {
        platform: 'win32',
        arch: 'arm64',
        binaryPath: 'C:\\missing\\ExpoModulesMacros.exe',
        expectedSubstrings: [
          'C:\\missing\\ExpoModulesMacros.exe',
          '@expo/modules-macros-win32-arm64',
          'Windows x64 and arm64',
          '--omit=optional',
          'pnpm run build',
        ],
      },
      {
        platform: 'freebsd',
        arch: 'x64',
        binaryPath: '/missing/freebsd/ExpoModulesMacros',
        expectedSubstrings: ['/missing/freebsd/ExpoModulesMacros', 'No binary is built for freebsd'],
      },
      {
        platform: 'linux',
        arch: 'riscv64',
        binaryPath: '/missing/linux-riscv64/ExpoModulesMacros',
        expectedSubstrings: [
          '/missing/linux-riscv64/ExpoModulesMacros',
          'No binary is built for linux riscv64',
          'Linux x64 and arm64 with glibc',
        ],
      },
      {
        platform: 'win32',
        arch: 'ia32',
        binaryPath: 'C:\\missing\\win32-ia32\\ExpoModulesMacros.exe',
        expectedSubstrings: [
          'C:\\missing\\win32-ia32\\ExpoModulesMacros.exe',
          'No binary is built for win32 ia32',
          'Windows x64 and arm64',
        ],
      },
    ];

    for (const testCase of cases) {
      await t.test(`${testCase.platform}-${testCase.arch}`, async (subtest) => {
        withPlatform(subtest, testCase.platform, testCase.arch);
        mockExecFile(subtest, (_call, callback) => {
          const error = Object.assign(new Error('spawn ENOENT'), { code: 'ENOENT' });
          callback(error, '', '');
        });

        await assert.rejects(
          () => wrapper.scanPackages(['/tmp'], { binaryPath: testCase.binaryPath }),
          (error) => {
            assert.ok(error instanceof wrapper.ScannerError);
            assert.equal(error.exitCode, null);
            assert.equal(error.stderr, '');
            for (const expected of testCase.expectedSubstrings) {
              assert.ok(
                error.message.includes(expected),
                `Expected "${error.message}" to include "${expected}"`
              );
            }
            return true;
          }
        );
      });
    }
  });

  it('reports non-zero exit code and stderr', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('Command failed'), { code: 2 });
      callback(error, '', 'error: unknown option --bogus\n');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, 2);
        assert.equal(error.stderr, 'error: unknown option --bogus\n');
        assert.equal(
          error.message,
          '`ExpoModulesMacros scan-packages` failed: error: unknown option --bogus'
        );
        return true;
      }
    );
  });

  it('falls back to error.message when stderr is empty and maps non-numeric codes to null', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('permission denied'), { code: 'EACCES' });
      callback(error, '', '   \n');
    });

    await assert.rejects(
      () => wrapper.scanExports(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.equal(error.stderr, '   \n');
        assert.equal(error.message, '`ExpoModulesMacros scan-exports` failed: permission denied');
        return true;
      }
    );
  });

  it('reports a timeout when timeout > 0 and the child was killed', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('Command failed'), { code: null, killed: true });
      callback(error, '', 'partial stderr');
    });

    await assert.rejects(
      () =>
        wrapper.expandMacros(['File.swift'], {
          binaryPath: '/tools/ExpoModulesMacros',
          timeout: 250,
        }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.equal(error.stderr, 'partial stderr');
        assert.equal(error.message, '`ExpoModulesMacros expand` timed out after 250 ms.');
        return true;
      }
    );
  });

  it('does not report a timeout when killed without a configured timeout', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('Killed by signal'), { code: null, killed: true });
      callback(error, '', '');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.equal(error.message, '`ExpoModulesMacros scan-packages` failed: Killed by signal');
        return true;
      }
    );
  });

  it('throws ScannerError on invalid JSON output', async (t) => {
    mockExecFile(t, (_call, callback) => {
      callback(null, '{invalid json', 'some warning\n');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.equal(error.stderr, 'some warning\n');
        assert.match(error.message, /^Could not parse the scanner's JSON output:/);
        return true;
      }
    );
  });

  it('preserves error.message alongside stderr warnings when exitCode is null', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('stdout maxBuffer length exceeded'), {
        code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER',
      });
      callback(error, '', 'warning: could not read Unreadable.swift\n');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.ok(error.message.includes('stdout maxBuffer length exceeded'));
        assert.ok(error.message.includes('warning: could not read Unreadable.swift'));
        return true;
      }
    );
  });

  it('reports signal termination without leaking argv or duplicating stderr', async (t) => {
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(
        new Error('Command failed: /tools/ExpoModulesMacros scan-packages -- /secret/pkg\nwarning: boom\n'),
        { code: null, signal: 'SIGSEGV' }
      );
      callback(error, '', 'warning: boom\n');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/secret/pkg'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.equal(error.exitCode, null);
        assert.equal(
          error.message,
          '`ExpoModulesMacros scan-packages` failed: terminated by signal SIGSEGV\nwarning: boom'
        );
        assert.ok(!error.message.includes('/secret/pkg'));
        return true;
      }
    );
  });

  it('explains glibc requirement when ENOENT occurs for an existing binary on Linux', async (t) => {
    const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'expo-macros-musl-'));
    const existingBinary = path.join(tempDir, 'ExpoModulesMacros');
    fs.writeFileSync(existingBinary, 'fake-elf');
    t.after(() => fs.rmSync(tempDir, { recursive: true, force: true }));

    withPlatform(t, 'linux', 'x64');
    mockExecFile(t, (_call, callback) => {
      const error = Object.assign(new Error('spawn ENOENT'), { code: 'ENOENT' });
      callback(error, '', '');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: existingBinary }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerError);
        assert.ok(error.message.includes('glibc 2.34'));
        assert.ok(error.message.includes('musl'));
        return true;
      }
    );
  });

  it('throws ScannerError when JSON output is not an object or lacks numeric schemaVersion', async (t) => {
    for (const raw of ['null', '[]', '"text"', '{}', '{"schemaVersion":"2"}', '{"schemaVersion":1.5}']) {
      await t.test(`payload ${raw}`, async (subtest) => {
        mockExecFile(subtest, (_call, callback) => {
          callback(null, raw, 'stderr note\n');
        });

        await assert.rejects(
          () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
          (error) => {
            assert.ok(error instanceof wrapper.ScannerError);
            assert.equal(error.exitCode, null);
            assert.equal(error.stderr, 'stderr note\n');
            return true;
          }
        );
      });
    }
  });
});

describe('ScannerSchemaVersionError handling', () => {
  it('throws for scanPackages schema mismatch', async (t) => {
    const found = wrapper.SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION + 1;
    mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(makePackagesPayload(found)), '');
    });

    await assert.rejects(
      () => wrapper.scanPackages(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerSchemaVersionError);
        assert.equal(error.name, 'ScannerSchemaVersionError');
        assert.equal(error.command, 'scan-packages');
        assert.equal(error.found, found);
        assert.equal(error.expected, wrapper.SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION);
        return true;
      }
    );
  });

  it('throws for scanExports schema mismatch', async (t) => {
    const found = wrapper.SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION + 1;
    mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(makeExportsPayload(found)), '');
    });

    await assert.rejects(
      () => wrapper.scanExports(['/tmp'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerSchemaVersionError);
        assert.equal(error.command, 'scan-exports');
        assert.equal(error.found, found);
        assert.equal(error.expected, wrapper.SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION);
        return true;
      }
    );
  });

  it('throws for expandMacros schema mismatch', async (t) => {
    const found = wrapper.SUPPORTED_EXPAND_SCHEMA_VERSION + 1;
    mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(makeExpandPayload(found)), '');
    });

    await assert.rejects(
      () => wrapper.expandMacros(['File.swift'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerSchemaVersionError);
        assert.equal(error.command, 'expand');
        assert.equal(error.found, found);
        assert.equal(error.expected, wrapper.SUPPORTED_EXPAND_SCHEMA_VERSION);
        return true;
      }
    );
  });

  it('throws for fixMacros schema mismatch', async (t) => {
    const found = wrapper.SUPPORTED_FIX_SCHEMA_VERSION + 1;
    mockExecFile(t, (_call, callback) => {
      callback(null, JSON.stringify(makeFixPayload(found)), '');
    });

    await assert.rejects(
      () => wrapper.fixMacros(['File.swift'], { binaryPath: '/tools/ExpoModulesMacros' }),
      (error) => {
        assert.ok(error instanceof wrapper.ScannerSchemaVersionError);
        assert.equal(error.command, 'fix');
        assert.equal(error.found, found);
        assert.equal(error.expected, wrapper.SUPPORTED_FIX_SCHEMA_VERSION);
        return true;
      }
    );
  });
});

describe('getScannerBinaryPath', () => {
  it('returns apple/ExpoModulesMacros on darwin', (t) => {
    withPlatform(t, 'darwin', 'arm64');
    assert.equal(
      wrapper.getScannerBinaryPath(),
      path.join(repoRoot, 'apple', 'ExpoModulesMacros')
    );
  });

  it('resolves the installed optional package on linux', (t) => {
    withPlatform(t, 'linux', 'x64');
    const pkgDir = path.join(repoRoot, 'fake-node-modules', '@expo', 'modules-macros-linux-x64');
    mockResolveFilename(t, (request, fallback) => {
      if (request === '@expo/modules-macros-linux-x64/package.json') {
        return path.join(pkgDir, 'package.json');
      }
      return fallback();
    });

    assert.equal(wrapper.getScannerBinaryPath(), path.join(pkgDir, 'ExpoModulesMacros'));
  });

  it('falls back to platforms/linux-<arch> when the optional package is absent', (t) => {
    withPlatform(t, 'linux', 'arm64');
    mockResolveFilename(t, (request, fallback) => {
      if (request === '@expo/modules-macros-linux-arm64/package.json') {
        throw Object.assign(new Error('Cannot find module'), { code: 'MODULE_NOT_FOUND' });
      }
      return fallback();
    });

    assert.equal(
      wrapper.getScannerBinaryPath(),
      path.join(repoRoot, 'platforms', 'linux-arm64', 'ExpoModulesMacros')
    );
  });

  it('resolves the installed optional package on win32 with .exe', (t) => {
    withPlatform(t, 'win32', 'x64');
    const pkgDir = path.join(repoRoot, 'fake-node-modules', '@expo', 'modules-macros-win32-x64');
    mockResolveFilename(t, (request, fallback) => {
      if (request === '@expo/modules-macros-win32-x64/package.json') {
        return path.join(pkgDir, 'package.json');
      }
      return fallback();
    });

    assert.equal(wrapper.getScannerBinaryPath(), path.join(pkgDir, 'ExpoModulesMacros.exe'));
  });

  it('falls back to platforms/win32-<arch> with .exe when the optional package is absent', (t) => {
    withPlatform(t, 'win32', 'arm64');
    mockResolveFilename(t, (request, fallback) => {
      if (request === '@expo/modules-macros-win32-arm64/package.json') {
        throw Object.assign(new Error('Cannot find module'), { code: 'MODULE_NOT_FOUND' });
      }
      return fallback();
    });

    assert.equal(
      wrapper.getScannerBinaryPath(),
      path.join(repoRoot, 'platforms', 'win32-arm64', 'ExpoModulesMacros.exe')
    );
  });
});

describe('bin CLI wrapper (build/cli.js)', () => {
  const cliPath = path.join(repoRoot, 'build', 'cli.js');

  it('starts with a node shebang and is executable on POSIX', () => {
    const firstLine = fs.readFileSync(cliPath, 'utf8').split('\n')[0];
    assert.equal(firstLine, '#!/usr/bin/env node');
    if (process.platform !== 'win32') {
      assert.notEqual(fs.statSync(cliPath).mode & 0o111, 0);
    }
  });

  it('prints usage and exits 2 on zero args without hanging in plugin server mode', () => {
    // Only run end-to-end when the host binary is present.
    if (!fs.existsSync(wrapper.getScannerBinaryPath())) {
      return;
    }
    const result = childProcess.spawnSync(process.execPath, [cliPath], {
      encoding: 'utf8',
      timeout: 15_000,
    });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /usage:/);
  });

  it('propagates binary non-zero exit status and signal on zero args instead of returning 2', (t) => {
    if (process.platform === 'win32') {
      return;
    }
    const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'expo-macros-cli-fail-'));
    const fakeExitBin = path.join(tempDir, 'ExpoModulesMacros-exit');
    const fakeSignalBin = path.join(tempDir, 'ExpoModulesMacros-signal');
    fs.writeFileSync(fakeExitBin, '#!/bin/sh\necho "missing glibc" >&2\nexit 127\n', { mode: 0o755 });
    fs.writeFileSync(fakeSignalBin, '#!/bin/sh\nkill -TERM $$\n', { mode: 0o755 });
    t.after(() => fs.rmSync(tempDir, { recursive: true, force: true }));

    const runWithFakeBinary = (fakeBin) =>
      childProcess.spawnSync(
        process.execPath,
        [
          '-e',
          'const [binMod, fakeBin, cli] = process.argv.slice(1); require(binMod).getScannerBinaryPath = () => fakeBin; process.argv = [process.execPath, cli]; require(cli);',
          path.join(repoRoot, 'build', 'binary.js'),
          fakeBin,
          cliPath,
        ],
        { encoding: 'utf8', timeout: 15_000 }
      );

    const exitResult = runWithFakeBinary(fakeExitBin);
    assert.equal(exitResult.status, 127);
    assert.match(exitResult.stderr, /missing glibc/);

    const signalResult = runWithFakeBinary(fakeSignalBin);
    assert.equal(signalResult.status, 128 + os.constants.signals.SIGTERM);
  });

  it('forwards --help and exits 0', () => {
    if (!fs.existsSync(wrapper.getScannerBinaryPath())) {
      return;
    }
    const result = childProcess.spawnSync(process.execPath, [cliPath, '--help'], {
      encoding: 'utf8',
      timeout: 15_000,
    });
    assert.equal(result.status, 0);
    assert.match(result.stdout, /usage:/);
  });
});
