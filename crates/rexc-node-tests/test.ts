#!/usr/bin/env bun
// Builds the fixture as a Node add-on and runs rexc-js-tests' scripts and the lifecycle cases under Bun and Node.
//   bun test.ts
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";

const here = import.meta.dir;
const run = (command: string[], options: { cwd?: string } = {}) =>
  spawnSync(command[0]!, command.slice(1), { cwd: options.cwd ?? here, encoding: "utf8", timeout: 120_000 });

const build = run(["cargo", "build", "--release", "--locked"]);
if (build.status !== 0) {
  console.error(build.stderr);
  process.exit(1);
}
const extension = process.platform === "darwin" ? "dylib" : process.platform === "win32" ? "dll" : "so";
const prefix = process.platform === "win32" ? "" : "lib";
const addon = join(here, "target", "rexc_node_tests.node");
copyFileSync(join(here, "target", "release", `${prefix}rexc_node_tests.${extension}`), addon);

mkdirSync(join(here, "target", "js"), { recursive: true });
for (const script of ["test", "drift"]) {
  const bundled = run(["bun", "build", `../rexc-js-tests/${script}.js`, "--target=node", `--outfile=target/js/${script}.js`]);
  if (bundled.status !== 0) {
    console.error(bundled.stderr);
    process.exit(1);
  }
}

const runtimes = [["bun"], ["node", "--expose-gc"]];
const cases: string[][] = [
  ["runner.mjs", addon, "target/js/test.js"],
  ["runner.mjs", addon, "target/js/drift.js"],
  ["runner.mjs", addon, "../rexc-js-tests/gate.js", "--async"],
  ["runner.mjs", addon, "../rexc-js-tests/lifetimes.js", "--async"],
  ...["exit", "listener", "signal", "uncaught", "teardown"].map((name) => ["lifecycle.mjs", addon, name]),
];
let failures = 0;
for (const runtime of runtimes) {
  for (const args of cases) {
    const result = run([...runtime, ...args]);
    const label = `${runtime[0]} ${args[0]} ${args.slice(2).join(" ")}`;
    const output = `${result.stdout}`.trim().split("\n").at(-1);
    if (result.status === 0) {
      console.log(`ok   ${label}  ${output}`);
    } else {
      failures++;
      console.log(`FAIL ${label} (exit ${result.status})\n${result.stdout}\n${result.stderr}`);
    }
  }
}
process.exit(failures ? 1 : 0);
