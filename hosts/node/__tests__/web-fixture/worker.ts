import { rexWebReady } from "@improvelabs/rexc/web";
import * as glue from "./.rex/web/rex_link.js";
import wasm from "./.rex/web/rex_link_bg.wasm";
import { WebRust } from "./stubs/typescript/WebRust.gen.web.ts";
import { WorkspaceShell } from "./stubs/typescript/WorkspaceShell.gen.web.ts";

await rexWebReady({ glue, wasm });

export default {
  async fetch() {
    return Response.json({
      sum: WebRust.combine(12, 30),
      state: await WorkspaceShell.echoState({ kind: "empty" }),
    });
  },
};
