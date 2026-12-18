// Services end to end (SERVICES.md 3 and 4): in services-fixture, the scene declares the `Greeting` service and calls
// it, and frame, which depends on the scene, provides it. Each backend this machine runs builds the app's link crate
// and calls `Scene.hello`, which greets through frame's provider; the start hooks run after the services are
// installed, the scene's before frame's. Android and iOS builds, and the run on an Android device, are in
// services-fixture/devices.ts.
//   bun test __tests__/services.test.ts
import { expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { buildNode, buildWeb, linkCrate, resolveModules, writeLinkCrate } from "../src/autolinking/index.ts";
import * as rexcWeb from "../src/web/index.ts";

const app = join(import.meta.dirname, "services-fixture");
const runner = join(app, "runner");
const GREETING = "Hello from frame, Rexc!";

// biome-ignore lint: the generated declarations type the module; here, loosely.
type Any = any;

test("Bun: JavaScript calls the scene, which greets through frame's service", async () => {
  const library = buildNode(resolveModules(app), { profile: "debug", out: join(app, ".rexc", "node") });
  const { loadRexcRustLibrary } = await import("../src/index.ts");
  const scene: Any = loadRexcRustLibrary(library).module("Scene");
  expect(scene.hello("Rexc")).toBe(GREETING);
  // The add-on has no host (platform modules are mocks there), so the host hook is skipped.
  expect(scene.started()).toEqual(["scene", "frame"]);

  const node = spawnSync(
    "node",
    [
      "--input-type=module",
      "-e",
      `const { loadRexcRustLibrary } = await import(${JSON.stringify(pathToFileURL(join(import.meta.dirname, "../src/index.ts")).href)});
       const scene = loadRexcRustLibrary(${JSON.stringify(library)}).module("Scene");
       console.log(JSON.stringify([scene.hello("Rexc"), scene.started()]));`,
    ],
    { encoding: "utf8" },
  );
  expect(node.status, node.stderr).toBe(0);
  expect(JSON.parse(node.stdout)).toEqual([GREETING, ["scene", "frame"]]);
}, 300_000);

test("web: the wasm library installs frame's provider before the scene is called", async () => {
  const built = buildWeb(resolveModules(app), { profile: "debug", out: join(app, ".rexc", "web") });
  const globals = globalThis as { RexcWebHost?: unknown };
  const previousHost = globals.RexcWebHost;
  try {
    await rexcWeb.rexcWebReady({ glueUrl: pathToFileURL(built.js).href, wasmUrl: pathToFileURL(built.wasm).href });
    const { Scene }: Any = await import("./services-fixture/modules/scene/src/generated/Scene.gen.web.ts");
    expect(Scene.hello("Rexc")).toBe(GREETING);
    // The web's registry is the page's own: the host hook runs.
    expect(Scene.started()).toEqual(["scene", "scene with a host", "frame"]);
  } finally {
    if (previousHost === undefined) delete globals.RexcWebHost;
    else globals.RexcWebHost = previousHost;
  }
}, 300_000);

test("Apple backend: a program that owns its link crate runs start() on this Mac", () => {
  if (process.platform !== "darwin") return;
  writeLinkCrate(linkCrate(resolveModules(runner)), runner);
  const run = spawnSync("cargo", ["run", "-q"], { cwd: join(runner, "rexc-services-runner"), encoding: "utf8" });
  expect(run.status, run.stderr).toBe(0);
  expect(run.stdout.trim().split("\n")).toEqual([
    "start: true",
    `hello: ${GREETING}`,
    "started: scene, scene with a host, frame",
  ]);
}, 300_000);
