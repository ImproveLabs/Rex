import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const moduleFile = new URL("./generated/typescript/Downloads.gen.ts", import.meta.url);
const manifest = JSON.parse(readFileSync(new URL("./generated/rexc.json", import.meta.url)));
const download = { cancel() {} };
const native = {
  __rexcFingerprint: manifest.modules[0].fingerprint,
  start() { return download; },
  __rexcExpect() { assert.fail("matching fingerprint registered expectations"); },
};

globalThis.expo = { modules: { Downloads: native } };
assert.equal((await import(`${moduleFile.href}?matching`)).Downloads, native);

let expected;
globalThis.expo.modules.Downloads = {
  ...native,
  __rexcFingerprint: "old",
  __rexcExpect(value) { expected = value; },
};
const { Downloads } = await import(`${moduleFile.href}?old`);
assert.deepEqual(expected, { Download: ["received", "cancel", "finished"] });
assert.equal(Downloads.start("file", () => {}), download);
