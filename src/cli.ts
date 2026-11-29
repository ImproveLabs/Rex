#!/usr/bin/env node

import { spawnSync } from 'node:child_process';
import os from 'node:os';

import { getScannerBinaryPath, missingBinaryMessage } from './binary';

function exitCodeFromSpawn(result: {
  status: number | null;
  signal: NodeJS.Signals | null;
}): number {
  if (result.signal) {
    const signalCode = (os.constants.signals as Record<string, number>)[result.signal];
    return typeof signalCode === 'number' ? 128 + signalCode : 1;
  }
  return result.status ?? 1;
}

const args = process.argv.slice(2);
const binaryPath = getScannerBinaryPath();

// Passing zero arguments to the native executable starts the Swift compiler plugin server on stdin.
// Print CLI usage to stderr and exit with usage code 2 instead, matching `ScannerCLI`.
if (args.length === 0) {
  const help = spawnSync(binaryPath, ['--help'], {
    stdio: ['ignore', 'pipe', 'inherit'],
    encoding: 'utf8',
  });
  if (help.error) {
    const code = (help.error as NodeJS.ErrnoException).code;
    process.stderr.write(`${code === 'ENOENT' ? missingBinaryMessage(binaryPath) : help.error.message}\n`);
    process.exit(1);
  }
  if (help.signal || help.status !== 0) {
    process.exit(exitCodeFromSpawn(help));
  }
  if (help.stdout) {
    process.stderr.write(help.stdout);
  }
  process.exit(2);
}

const result = spawnSync(binaryPath, args, { stdio: ['ignore', 'inherit', 'inherit'] });
if (result.error) {
  const code = (result.error as NodeJS.ErrnoException).code;
  process.stderr.write(`${code === 'ENOENT' ? missingBinaryMessage(binaryPath) : result.error.message}\n`);
  process.exit(1);
}
process.exit(exitCodeFromSpawn(result));
