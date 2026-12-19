// Serves floors/js cross-origin isolated. Usage: bun browser/serve.mjs [port]
const root = new URL("..", import.meta.url).pathname;
const port = Number(process.argv[2] ?? 8791);
const types = { ".html": "text/html", ".mjs": "text/javascript", ".js": "text/javascript", ".wasm": "application/wasm" };
Bun.serve({
  port,
  hostname: "127.0.0.1",
  async fetch(req) {
    const path = decodeURIComponent(new URL(req.url).pathname);
    if (path.includes("..")) return new Response("no", { status: 400 });
    const file = Bun.file(root + path.slice(1));
    if (!(await file.exists())) return new Response("not found", { status: 404 });
    const ext = path.slice(path.lastIndexOf("."));
    return new Response(file, { headers: { "Content-Type": types[ext] ?? "application/octet-stream", "Cross-Origin-Opener-Policy": "same-origin", "Cross-Origin-Embedder-Policy": "require-corp", "Cache-Control": "no-store" } });
  },
});
console.log(`http://127.0.0.1:${port}/browser/index.html`);
