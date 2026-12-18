import { expect, test } from "bun:test";
import { $ } from "bun";
import { Miniflare } from "miniflare";
import { join } from "node:path";
import { rexcWebReady } from "@improvelabs/rexc/web";
import * as glue from "./web-fixture/.rexc/web/rexc_link.js";

const fixture = join(import.meta.dir, "web-fixture");

test("incomplete and mixed sources are rejected by TypeScript and at runtime", async () => {
  const error = { code: "ERR_REXC_WEB_OPTIONS" };
  const wasm = new Uint8Array();
  const glueUrl = "/rexc_link.js";
  // @ts-expect-error Imported glue requires a wasm input.
  await expect(rexcWebReady({ glue })).rejects.toMatchObject(error);
  // @ts-expect-error A glue URL takes wasmUrl, not wasm.
  await expect(rexcWebReady({ glueUrl, wasm })).rejects.toMatchObject(error);
  const both = { glue, wasm, glueUrl };
  // @ts-expect-error Even a variable cannot select both loaders.
  await expect(rexcWebReady(both)).rejects.toMatchObject(error);
  // @ts-expect-error With imported glue, pass a URL as wasm.
  await expect(rexcWebReady({ glue, wasm, wasmUrl: "/other.wasm" })).rejects.toMatchObject(error);
});

test.each(["module", "bytes", "response", "url"])("static glue with wasm from %s", async (input) => {
  // Both Rexc and wasm-bindgen cache initialization. Start fresh for every input.
  await $`bun ${join(fixture, "static-init.ts")} ${input}`;
});

test("workerd loads the generated bindings with a static Wasm import", async () => {
  const { outputs } = await Bun.build({
    entrypoints: [join(fixture, "worker.ts")],
    target: "browser",
    external: ["*.wasm"],
  });
  const worker = new Miniflare({
    workers: [{
      config: {
        name: "rexc",
        compatibilityDate: "2026-01-01",
        manifest: {
          mainModule: "worker.js",
          modules: {
            "worker.js": { type: "esm", contents: await outputs[0]!.text() },
            ".rexc/web/rexc_link_bg.wasm": {
              type: "wasm",
              contents: await Bun.file(join(fixture, ".rexc/web/rexc_link_bg.wasm")).bytes(),
            },
          },
        },
      },
    }],
  });
  try {
    const response = await fetch(await worker.ready);
    expect(await response.json()).toEqual({ sum: 42, state: { kind: "empty" } });
  } finally {
    await worker.dispose();
  }
}, 30_000);
