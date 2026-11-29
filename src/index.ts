import { execFile } from 'node:child_process';
import path from 'node:path';

import {
  ExpandResult,
  ScanExportsResult,
  ScanPackagesResult,
  SUPPORTED_EXPAND_SCHEMA_VERSION,
  SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION,
  SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION,
} from './types';

export * from './types';

/** Options accepted by `scanPackages`, mirroring the CLI's `scan-packages` flags. */
export interface ScanPackagesOptions {
  /** Conditional compilation flags to treat as set, e.g. `['DEBUG']`. */
  defines?: string[];

  /** Overrides the scanner binary path. Defaults to the one shipped with this package. */
  binaryPath?: string;

  /** Milliseconds after which the scanner is killed and the scan fails. No limit by default. */
  timeout?: number;
}

/**
 * Options accepted by `scanExports`. The deep scan evaluates `#if` per platform with no flags set, so
 * it takes no define option.
 */
export interface ScanExportsOptions {
  /** Overrides the scanner binary path. Defaults to the one shipped with this package. */
  binaryPath?: string;

  /** Milliseconds after which the scanner is killed and the scan fails. No limit by default. */
  timeout?: number;
}

/** Options accepted by `expandMacros`, mirroring the CLI's `expand` flags. */
export interface ExpandMacrosOptions {
  /**
   * Limits the result to these symbols: a type (`'MyModule'`, `'MyModule.Options'`) or a member
   * (`'MyModule.greet'`). A member expands its type with only the declarations of that name. Each
   * symbol must be declared in one of the files, or the call fails with a `ScannerError`.
   */
  symbols?: string[];

  /** Returns only the diagnostics, with no expansions. */
  diagnosticsOnly?: boolean;

  /** Overrides the scanner binary path. Defaults to the one shipped with this package. */
  binaryPath?: string;

  /** Milliseconds after which the scanner is killed and the call fails. No limit by default. */
  timeout?: number;
}

/**
 * Thrown when the scanner exits non-zero. Exit code 2 is a usage error (bad subcommand or flags) and
 * 1 means the report couldn't be encoded; both put a message on stderr, carried here as `stderr`.
 */
export class ScannerError extends Error {
  constructor(
    message: string,
    readonly exitCode: number | null,
    readonly stderr: string
  ) {
    super(message);
    this.name = 'ScannerError';
  }
}

/** Thrown when the binary's output schema doesn't match what these types were written against. */
export class ScannerSchemaVersionError extends Error {
  constructor(
    readonly command: string,
    readonly found: number,
    readonly expected: number
  ) {
    super(
      `\`${command}\` returned schema version ${found}, but this package understands ${expected}. ` +
        'The scanner binary and this wrapper are out of sync; align their versions.'
    );
    this.name = 'ScannerSchemaVersionError';
  }
}

/**
 * The platforms whose binaries ship in packages of their own, one per architecture, with the
 * machines that those packages install on.
 */
const platformPackageMachines: Partial<Record<NodeJS.Platform, string>> = {
  win32: 'Windows x64 and arm64',
  linux: 'Linux x64 and arm64 with glibc',
};

/**
 * The package with the binary for the current platform and architecture, for example
 * `@expo/modules-macros-win32-x64` or `@expo/modules-macros-linux-arm64`. It is an optional
 * dependency of this package, and its `os`, `cpu` and (on Linux) `libc` fields make package managers
 * install it only on a matching machine.
 */
function platformBinaryPackageName(): string {
  return `@expo/modules-macros-${process.platform}-${process.arch}`;
}

/**
 * Absolute path to the scanner binary for the current platform. It doubles as the macro plugin
 * executable.
 *
 * - macOS: the universal binary shipped in this package, next to the Swift package rather than in a
 *   `bin` directory.
 * - Windows and Linux: `ExpoModulesMacros.exe` or `ExpoModulesMacros` from the package for the
 *   current platform and architecture (see `platformBinaryPackageName`). When that package isn't
 *   installed, for example in this repository, it falls back to the executable that `pnpm run build`
 *   writes to `platforms/<platform>-<arch>`.
 *
 * The path isn't checked here; running a missing binary fails with a `ScannerError` that says how to
 * get it.
 */
export function getScannerBinaryPath(): string {
  if (process.platform === 'darwin') {
    return path.join(__dirname, '..', 'apple', 'ExpoModulesMacros');
  }
  const fileName = process.platform === 'win32' ? 'ExpoModulesMacros.exe' : 'ExpoModulesMacros';
  try {
    const packageJson = require.resolve(`${platformBinaryPackageName()}/package.json`);
    return path.join(path.dirname(packageJson), fileName);
  } catch {
    return path.join(__dirname, '..', 'platforms', `${process.platform}-${process.arch}`, fileName);
  }
}

/** The message for a scanner binary that doesn't exist at `binaryPath`. */
function missingBinaryMessage(binaryPath: string): string {
  if (process.platform === 'darwin') {
    return `The scanner binary is missing at ${binaryPath}. Run \`pnpm run build\` in this package to build it.`;
  }
  const machines = platformPackageMachines[process.platform];
  if (machines === undefined) {
    return `The scanner binary is missing at ${binaryPath}. No binary is built for ${process.platform}.`;
  }
  return (
    `The scanner binary is missing at ${binaryPath}. It comes from the optional package ` +
    `${platformBinaryPackageName()}, which your package manager installs only on ${machines}. ` +
    'Reinstall dependencies without skipping optional ones (for example without `--omit=optional`), ' +
    'or run `pnpm run build` in this package to build it locally.'
  );
}

/**
 * Runs a scanner subcommand and parses its JSON report.
 *
 * Callers separate options from positional paths with `--`, so paths that start with `-` (such as
 * `-h` or `--define`) are passed verbatim instead of being interpreted as CLI flags.
 *
 * Output is buffered rather than streamed: the report is only usable once complete. Scanning all of
 * `expo/packages` produces ~17 KB, so the raised `maxBuffer` is headroom for a far larger tree
 * rather than a limit anything is expected to approach.
 */
function runScanner<T>(binaryPath: string, args: string[], timeout = 0): Promise<T> {
  // The error messages name only the subcommand: the paths can be hundreds of package roots.
  const command = `${path.basename(binaryPath)} ${args[0]}`;
  return new Promise((resolve, reject) => {
    const child = execFile(
      binaryPath,
      args,
      { maxBuffer: 64 * 1024 * 1024, encoding: 'utf8', timeout },
      (error, stdout, stderr) => {
        if (error) {
          // A spawn failure reports a string `code` (e.g. 'ENOENT'); a non-zero exit reports a
          // number. Only the latter is an exit status.
          const exitCode = typeof error.code === 'number' ? error.code : null;
          if (error.code === 'ENOENT') {
            reject(
              new ScannerError(
                missingBinaryMessage(binaryPath),
                null,
                stderr
              )
            );
            return;
          }
          if (timeout > 0 && error.killed) {
            reject(new ScannerError(`\`${command}\` timed out after ${timeout} ms.`, null, stderr));
            return;
          }
          reject(
            new ScannerError(
              `\`${command}\` failed: ${stderr.trim() || error.message}`,
              exitCode,
              stderr
            )
          );
          return;
        }

        try {
          resolve(JSON.parse(stdout) as T);
        } catch (parseError) {
          reject(
            new ScannerError(
              `Could not parse the scanner's JSON output: ${(parseError as Error).message}`,
              null,
              stderr
            )
          );
        }
      }
    );
    // The scanner never reads stdin. An executable without the scanner CLI would start the macro
    // plugin server instead and wait on stdin forever.
    child.stdin?.end();
  });
}

/**
 * Fast scan for top-level `@ExpoModule`, `@SharedObject`, `@JSClass` and `@ExpoView` classes, for autolinking. Each
 * path is a `.swift` file or a directory, scanned recursively.
 *
 * Conditions the scan can't answer statically come back in `warnings` rather than throwing, so the
 * caller can surface them alongside its own diagnostics.
 */
export async function scanPackages(
  paths: string[],
  options: ScanPackagesOptions = {}
): Promise<ScanPackagesResult> {
  if (paths.length === 0) {
    throw new TypeError('scanPackages requires at least one path');
  }

  const args = ['scan-packages'];
  for (const define of options.defines ?? []) {
    args.push('--define', define);
  }
  args.push('--', ...paths);

  const result = await runScanner<ScanPackagesResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    args,
    options.timeout
  );

  if (result.schemaVersion !== SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION) {
    throw new ScannerSchemaVersionError(
      'scan-packages',
      result.schemaVersion,
      SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION
    );
  }
  return result;
}

/** @deprecated Renamed to `scanPackages`. */
export const scanModules = scanPackages;

/** @deprecated Renamed to `ScanPackagesOptions`. */
export type ScanModulesOptions = ScanPackagesOptions;

/**
 * Deep scan of the full JS-exported surface, for TypeScript type generation. Each path is a `.swift`
 * file or a directory, scanned recursively.
 *
 * Each declaration and member reports the Apple OSes whose `#if` conditions and `@available`
 * attributes include it. `#if` is read only where the runtime sees what it holds: around types,
 * `@Event` members, and enum cases. No define option is taken: a condition on a custom flag never holds, so
 * what it guards is not reported.
 */
export async function scanExports(
  paths: string[],
  options: ScanExportsOptions = {}
): Promise<ScanExportsResult> {
  if (paths.length === 0) {
    throw new TypeError('scanExports requires at least one path');
  }

  const result = await runScanner<ScanExportsResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    ['scan-exports', '--', ...paths],
    options.timeout
  );

  if (result.schemaVersion !== SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION) {
    throw new ScannerSchemaVersionError(
      'scan-exports',
      result.schemaVersion,
      SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION
    );
  }
  return result;
}

/**
 * Expands the Expo macros in process, without a build, and returns the generated
 * code with the syntax errors and the macro diagnostics. The macros only read the syntax tree, so
 * the code is what the compiler gets, except for the names that a macro makes unique. Errors that
 * need type checking, for example a type that doesn't conform to a protocol, still need a build.
 *
 * Each path is a `.swift` file, which is always expanded and keeps its path in the result, or a
 * directory. A directory is walked like the scans walk it, and only its files that use one of the
 * macros are expanded, with their absolute paths.
 *
 * Error diagnostics don't make the call fail: check `severity` in `diagnostics`. Only an input that
 * can't be expanded (a missing path, a file that isn't Swift, a symbol that no file declares) throws
 * a `ScannerError`.
 */
export async function expandMacros(
  paths: string[],
  options: ExpandMacrosOptions = {}
): Promise<ExpandResult> {
  if (paths.length === 0) {
    throw new TypeError('expandMacros requires at least one path');
  }

  const args = ['expand', '--json'];
  for (const symbol of options.symbols ?? []) {
    args.push('--symbol', symbol);
  }
  if (options.diagnosticsOnly) {
    args.push('--diagnostics-only');
  }
  args.push('--', ...paths);

  const result = await runScanner<ExpandResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    args,
    options.timeout
  );

  if (result.schemaVersion !== SUPPORTED_EXPAND_SCHEMA_VERSION) {
    throw new ScannerSchemaVersionError('expand', result.schemaVersion, SUPPORTED_EXPAND_SCHEMA_VERSION);
  }
  return result;
}
