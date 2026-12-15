import { expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { webStubs } from "../scripts/web-stubs.ts";

test("wasm round trips use current generated bindings", () => {
  for (const { path, text } of webStubs()) {
    expect(readFileSync(path, "utf8"), `Run bun scripts/web-stubs.ts to refresh ${path}`).toBe(text);
  }
});

test("all generated web bindings typecheck against the Rex web runtime", () => {
  const root = join(import.meta.dir, "..");
  const tsc = spawnSync(join(root, "node_modules/.bin/tsc"), ["--noEmit", "-p", "__tests__/tsconfig.web.json"], {
    cwd: root,
    encoding: "utf8",
  });
  expect(tsc.status, tsc.stdout + tsc.stderr).toBe(0);
}, 60_000);
