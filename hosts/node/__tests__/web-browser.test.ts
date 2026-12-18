import { describe, expect, test } from "bun:test";
import { $ } from "bun";
import { join } from "node:path";
import { mkdirSync, writeFileSync } from "node:fs";

const fixtureRoot = join(import.meta.dir, "web-fixture");

describe("rexc web browser", () => {
  test("round-trips in headless Camoufox", async () => {
    const session = `-s=rexc-web-${process.pid}`;
    const www = join(fixtureRoot, ".www");
    mkdirSync(www, { recursive: true });
    await Bun.build({
      entrypoints: [join(fixtureRoot, "browser-test.ts")],
      outdir: www,
      target: "browser",
      alias: {
        "@improvelabs/rexc/web": join(import.meta.dir, "../src/web/index.ts"),
      },
    });
    writeFileSync(
      join(www, "index.html"),
      '<!DOCTYPE html><html><body data-result="pending"><script type="module" src="./browser-test.js"></script></body></html>',
    );

    const server = Bun.serve({
      port: 0,
      async fetch(req) {
        const path = new URL(req.url).pathname;
        if (path === "/" || path === "/index.html") {
          return new Response(Bun.file(join(www, "index.html")), { headers: { "content-type": "text/html" } });
        }
        if (path.startsWith("/.rexc/web/")) {
          const file = join(fixtureRoot, path.slice(1));
          return new Response(Bun.file(file));
        }
        const file = join(www, path.replace(/^\//, ""));
        if (!(await Bun.file(file).exists())) return new Response("not found", { status: 404 });
        return new Response(Bun.file(file));
      },
    });

    const url = `http://127.0.0.1:${server.port}/`;
    try {
      await $`camoufox-browser ${session} open ${url}`.quiet();
      const readResult = `() => document.body.getAttribute('data-result')`;
      await Bun.sleep(1000);
      const result = await $`camoufox-browser ${session} --raw eval ${readResult}`.text();
      expect(result.trim().replace(/^"|"$/g, "")).toBe("ok");
    } finally {
      server.stop();
      await $`camoufox-browser ${session} close`.quiet().nothrow();
    }
  }, 60_000);
});
