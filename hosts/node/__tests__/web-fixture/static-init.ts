import assert from "node:assert/strict";
import { rexcWebReady } from "@improvelabs/rexc/web";
import * as glue from "./.rexc/web/rexc_link.js";
import { WebFixturePlatform } from "./platform.ts";
import { WebRust } from "./stubs/typescript/WebRust.gen.web.ts";
import { WorkspaceShell } from "./stubs/typescript/WorkspaceShell.gen.web.ts";

const url = new URL("./.rexc/web/rexc_link_bg.wasm", import.meta.url);
const bytes = await Bun.file(url).bytes();
const inputs = {
  module: new WebAssembly.Module(bytes),
  bytes,
  response: new Response(bytes, { headers: { "Content-Type": "application/wasm" } }),
  url,
};
const wasm = inputs[process.argv[2] as keyof typeof inputs];
await rexcWebReady({ glue, wasm, platform: WebFixturePlatform });
assert.equal(WebRust.combine(12, 30), 42);
assert.equal(WebRust.platformScale(3), "3");
assert.deepEqual(await WorkspaceShell.echoState({ kind: "empty" }), { kind: "empty" });
