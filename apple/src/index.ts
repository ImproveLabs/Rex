import { execFile } from 'node:child_process';
import path from 'node:path';

import { getScannerBinaryPath, missingBinaryMessage } from './binary';
import {
  ExpandResult,
  FixResult,
  ScanExportsResult,
  ScanPackagesResult,
  SUPPORTED_EXPAND_SCHEMA_VERSION,
  SUPPORTED_FIX_SCHEMA_VERSION,
  SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION,
  SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION,
} from './types';

export { getScannerBinaryPath } from './binary';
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

/** Options accepted by `fixMacros`, mirroring the CLI's `fix` flags. */
export interface FixMacrosOptions {
  /**
   * Limits fixes to these symbols: a type (`'MyModule'`, `'MyModule.Options'`) or a member
   * (`'MyModule.greet'`). Each symbol must be declared in one of the files, or the call fails with
   * a `ScannerError`.
   */
  symbols?: string[];

  /** Computes Fix-Its and remaining diagnostics without modifying files on disk. */
  dryRun?: boolean;

  /** Applies only Fix-Its attached to error diagnostics, skipping warnings. */
  onlyErrors?: boolean;

  /** Overrides the scanner binary path. Defaults to the one shipped with this package. */
  binaryPath?: string;

  /** Milliseconds after which the scanner is killed and the call fails. No limit by default. */
  timeout?: number;
}

/**
 * Thrown when invoking the scanner fails: a non-zero exit code (for example exit code 2 for usage
 * errors or 1 for encoding errors), a spawn error (`ENOENT`, `EACCES`), a timeout, a `maxBuffer`
 * overflow, signal termination, or invalid JSON output. Spawn, timeout, signal, buffer, and JSON
 * errors have `exitCode: null`.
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
 * Runs a scanner subcommand, validates its JSON envelope and `schemaVersion`, and returns the
 * parsed report.
 *
 * Callers separate options from positional paths with `--`, so paths that start with `-` (such as
 * `-h` or `--define`) are passed verbatim instead of being interpreted as CLI flags.
 *
 * Output is buffered rather than streamed: the report is only usable once complete. Scanning all of
 * `expo/packages` produces ~17 KB, so the raised `maxBuffer` is headroom for a far larger tree
 * rather than a limit anything is expected to approach.
 */
function runScanner<T>(
  binaryPath: string,
  args: string[],
  expectedSchemaVersion: number,
  timeout = 0
): Promise<T> {
  // The error messages name only the subcommand: the paths can be hundreds of package roots.
  const subcommand = args[0];
  const command = `${path.basename(binaryPath)} ${subcommand}`;
  return new Promise((resolve, reject) => {
    const child = execFile(
      binaryPath,
      args,
      { maxBuffer: 64 * 1024 * 1024, encoding: 'utf8', timeout },
      (error, stdout, stderr) => {
        if (error) {
          // A spawn/buffer/signal failure reports a string or null `code`; a non-zero exit reports
          // a number. Only the latter is an exit status.
          const exitCode = typeof error.code === 'number' ? error.code : null;
          if (error.code === 'ENOENT') {
            reject(new ScannerError(missingBinaryMessage(binaryPath), null, stderr));
            return;
          }
          if (timeout > 0 && error.killed) {
            reject(new ScannerError(`\`${command}\` timed out after ${timeout} ms.`, null, stderr));
            return;
          }
          const trimmedStderr = stderr.trim();
          // When `exitCode === null` (for example `maxBuffer` exceeded or signal termination), keep
          // the failure reason even if warnings were written to stderr. Format signal terminations
          // explicitly so we don't leak Node's default `"Command failed: <argv>\n<stderr>"`.
          let detail: string;
          if (exitCode === null) {
            const reason = error.signal
              ? `terminated by signal ${error.signal}`
              : error.message;
            detail =
              trimmedStderr && !reason.includes(trimmedStderr)
                ? `${reason}\n${trimmedStderr}`
                : reason;
          } else {
            detail = trimmedStderr || error.message;
          }
          reject(new ScannerError(`\`${command}\` failed: ${detail}`, exitCode, stderr));
          return;
        }

        let parsed: unknown;
        try {
          parsed = JSON.parse(stdout);
        } catch (parseError) {
          reject(
            new ScannerError(
              `Could not parse the scanner's JSON output: ${(parseError as Error).message}`,
              null,
              stderr
            )
          );
          return;
        }

        if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
          reject(
            new ScannerError(
              "Could not parse the scanner's JSON output: expected a JSON object.",
              null,
              stderr
            )
          );
          return;
        }

        const version = (parsed as { schemaVersion?: unknown }).schemaVersion;
        if (typeof version !== 'number' || !Number.isInteger(version)) {
          reject(
            new ScannerError(
              "Could not parse the scanner's JSON output: missing numeric schemaVersion.",
              null,
              stderr
            )
          );
          return;
        }

        if (version !== expectedSchemaVersion) {
          reject(new ScannerSchemaVersionError(subcommand, version, expectedSchemaVersion));
          return;
        }

        resolve(parsed as T);
      }
    );
    // The scanner never reads stdin. An executable without the scanner CLI would start the macro
    // plugin server instead and wait on stdin forever.
    child.stdin?.end();
  });
}

/**
 * Fast scan for top-level `@ExpoModule`, `@SharedObject`, `@JSClass` classes and `@ExpoView`
 * classes or SwiftUI `View` structs, for autolinking. Each path is a `.swift` file or a directory,
 * scanned recursively.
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

  return runScanner<ScanPackagesResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    args,
    SUPPORTED_SCAN_PACKAGES_SCHEMA_VERSION,
    options.timeout
  );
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

  return runScanner<ScanExportsResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    ['scan-exports', '--', ...paths],
    SUPPORTED_SCAN_EXPORTS_SCHEMA_VERSION,
    options.timeout
  );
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

  return runScanner<ExpandResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    args,
    SUPPORTED_EXPAND_SCHEMA_VERSION,
    options.timeout
  );
}

/**
 * Applies the Fix-Its attached to macro diagnostics in place (or simulates them with `dryRun`) and
 * returns the structured `FixResult` with applied Fix-Its, skipped Fix-Its, remaining diagnostics,
 * and any per-file write error.
 *
 * Remaining diagnostics or per-file write errors do not make the call throw: inspect `writeError`
 * and `remainingDiagnostics` on each entry of `files`. Invalid inputs (missing path, non-Swift
 * file, unknown symbol) throw a `ScannerError`.
 */
export async function fixMacros(
  paths: string[],
  options: FixMacrosOptions = {}
): Promise<FixResult> {
  if (paths.length === 0) {
    throw new TypeError('fixMacros requires at least one path');
  }

  const args = ['fix', '--json'];
  for (const symbol of options.symbols ?? []) {
    args.push('--symbol', symbol);
  }
  if (options.dryRun) {
    args.push('--dry-run');
  }
  if (options.onlyErrors) {
    args.push('--only-errors');
  }
  args.push('--', ...paths);

  return runScanner<FixResult>(
    options.binaryPath ?? getScannerBinaryPath(),
    args,
    SUPPORTED_FIX_SCHEMA_VERSION,
    options.timeout
  );
}
