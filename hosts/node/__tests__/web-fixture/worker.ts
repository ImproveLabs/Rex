import { rexcWebReady } from "@improvelabs/rexc/web";
import * as glue from "./.rexc/web/rexc_link.js";
import wasm from "./.rexc/web/rexc_link_bg.wasm";
import { WebRust } from "./stubs/typescript/WebRust.gen.web.ts";
import { WorkspaceShell } from "./stubs/typescript/WorkspaceShell.gen.web.ts";

await rexcWebReady({ glue, wasm });

export default {
  async fetch() {
    return Response.json({
      sum: WebRust.combine(12, 30),
      state: await WorkspaceShell.echoState({ kind: "empty" }),
    });
  },
};
