import { beforeAll, expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const ready = join(root, "dist/src/web/ready.js");

beforeAll(() => {
  execFileSync("bun", ["run", "build"], { cwd: root });
}, 60_000);

test("Metro sees the ignore directive first in the published glue import", () => {
  const loader = readFileSync(ready, "utf8");
  const glueImport = loader.match(/import\(.*\bglueUrl\b.*\)/)?.[0];
  expect(glueImport).toStartWith("import(/* @metro-ignore */");
});

test.each(["ts", "js"])("the published loader imports relative .%s glue as JavaScript", async (ext) => {
  // Each loader caches its first initialization. Give each case a fresh module.
  const { rexcWebReady } = await import(`${ready}?${ext}`);
  const wasmUrl = new URL("./web-fixture/.rexc/web/rexc_link_bg.wasm", import.meta.url).href;
  const glueUrl = `../../../__tests__/web-fixture/.rexc/web/rexc_link.${ext}`;
  // The source runtime's round-trip tests share this global with the built runtime.
  const globals = globalThis as { RexcWebHost?: unknown };
  const previousHost = globals.RexcWebHost;
  try {
    await expect(rexcWebReady({ glueUrl, wasmUrl })).resolves.toBeUndefined();
  } finally {
    if (previousHost === undefined) delete globals.RexcWebHost;
    else globals.RexcWebHost = previousHost;
  }
});
