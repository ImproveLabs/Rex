import fs from 'node:fs';
import path from 'node:path';

/**
 * The platforms whose binaries ship in packages of their own, one per architecture, with their
 * supported architectures and a human-readable description.
 */
const supportedPlatformPackages: Partial<
  Record<NodeJS.Platform, { archs: readonly string[]; machines: string }>
> = {
  win32: { archs: ['x64', 'arm64'], machines: 'Windows x64 and arm64' },
  linux: { archs: ['x64', 'arm64'], machines: 'Linux x64 and arm64 with glibc' },
};

/**
 * The package with the binary for the current platform and architecture, for example
 * `@expo/modules-macros-win32-x64` or `@expo/modules-macros-linux-arm64`. It is an optional
 * dependency of this package, and its `os`, `cpu` and (on Linux) `libc` fields make package managers
 * install it only on a matching machine.
 */
export function platformBinaryPackageName(): string {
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

/** The message for a scanner binary that failed to spawn with `ENOENT` at `binaryPath`. */
export function missingBinaryMessage(binaryPath: string): string {
  if (process.platform === 'linux' && fs.existsSync(binaryPath)) {
    return (
      `The scanner binary exists at ${binaryPath}, but could not be executed (ENOENT). ` +
      'On Linux, prebuilt binaries require glibc 2.34 or newer and do not run on musl distributions such as Alpine Linux.'
    );
  }
  if (process.platform === 'darwin') {
    return `The scanner binary is missing at ${binaryPath}. Run \`pnpm run build\` in this package to build it.`;
  }
  const platformInfo = supportedPlatformPackages[process.platform];
  if (platformInfo === undefined) {
    return `The scanner binary is missing at ${binaryPath}. No binary is built for ${process.platform}.`;
  }
  if (!platformInfo.archs.includes(process.arch)) {
    return (
      `The scanner binary is missing at ${binaryPath}. No binary is built for ` +
      `${process.platform} ${process.arch} (supported: ${platformInfo.machines}).`
    );
  }
  return (
    `The scanner binary is missing at ${binaryPath}. It comes from the optional package ` +
    `${platformBinaryPackageName()}, which your package manager installs only on ${platformInfo.machines}. ` +
    'Reinstall dependencies without skipping optional ones (for example without `--omit=optional`), ' +
    'or run `pnpm run build` in this package to build it locally.'
  );
}
