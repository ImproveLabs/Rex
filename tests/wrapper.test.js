'use strict';

const assert = require('node:assert/strict');
const childProcess = require('node:child_process');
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
