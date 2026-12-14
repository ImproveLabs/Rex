import { describe, expect, test } from "bun:test";
import { spawn, spawnSync } from "node:child_process";
import { join } from "node:path";
import { mkdirSync, writeFileSync } from "node:fs";

const fixtureRoot = join(import.meta.dir, "web-fixture");

describe("rex web browser", () => {
  test("round-trips in headless Camoufox", async () => {
    const www = join(fixtureRoot, ".www");
    mkdirSync(www, { recursive: true });
    await Bun.build({
      entrypoints: [join(fixtureRoot, "browser-test.ts")],
      outdir: www,
      target: "browser",
      alias: {
        "@improvelabs/rex/web": join(import.meta.dir, "../src/web/index.ts"),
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
        if (path.startsWith("/.rex/web/")) {
          const file = join(fixtureRoot, path.slice(1));
          return new Response(Bun.file(file));
        }
        const file = join(www, path.replace(/^\//, ""));
        if (!(await Bun.file(file).exists())) return new Response("not found", { status: 404 });
        return new Response(Bun.file(file));
      },
    });

    const url = `http://127.0.0.1:${server.port}/`;
    await new Promise<void>((resolve, reject) => {
      const open = spawn("camoufox-browser", ["-s=rex-web", "open", url], { stdio: "ignore" });
      const timer = setTimeout(resolve, 8000);
      open.on("error", reject);
      open.on("exit", (code) => {
        clearTimeout(timer);
        if (code === 0) resolve();
        else reject(new Error(`camoufox-browser open exited ${code}`));
      });
    });
    await Bun.sleep(1000);
    const result = spawnSync(
      "camoufox-browser",
      ["-s=rex-web", "--raw", "eval", "() => document.body.getAttribute('data-result')"],
      { encoding: "utf8" },
    );
    spawnSync("camoufox-browser", ["-s=rex-web", "close"]);
    server.stop();
    expect(result.status).toBe(0);
    expect(result.stdout.trim().replace(/^"|"$/g, "")).toBe("ok");
  }, 60_000);
});