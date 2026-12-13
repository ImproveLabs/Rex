// The generator's cases, shared by `bun test` and `node --test`: generate from both fixture
// manifests, typecheck the output with tsc together with typed calls (and calls that must not
// compile), and run those calls through the generated loader.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { generate } from "../src/typegen.ts";
import { add, asyncEcho, loadEverything, loadCounter, type Shape } from "./generated/fixture.gen.ts";

const root = join(import.meta.dirname, "..");
const manifest = (name: string) => JSON.parse(readFileSync(join(root, "__tests__/fixtures", `${name}/rex.json`), "utf8"));

export const cases: Record<string, () => unknown | Promise<unknown>> = {
  "the checked-in fixture types match the generator, and embed the fingerprints instead of a manifest": () => {
    const fresh = generate({
      manifest: manifest("RexNodeFixture"),
      library: { path: "../fixtures/RexNodeFixture/libRexNodeFixture.dylib", base: "module" },
      runtime: "../../src/index.ts",
      source: "rex.json",
    });
    assert.equal(fresh, readFileSync(join(root, "__tests__/generated/fixture.gen.ts"), "utf8"));
    assert.match(fresh, /classes: \{/);
    assert.doesNotMatch(fresh, /rex\.json"\)/);
  },

  "named functions forward sync and async calls, leaving ambiguous names on their modules": async () => {
    assert.equal(add(2, 3), 5);
    assert.equal(await asyncEcho("x", {}), "x");
    const api = await import("./generated/fixture.gen.ts");
    assert.equal("increment" in api, false);
    assert.equal("current" in api, false);
  },

  "reserved exports stay on their module": () => {
    const document = manifest("RexNodeFixture");
    const module = document.modules[0];
    module.members = ["then", "loadLibrary", "loadEverything", "class", "not-valid"].map(
      (javascriptName) => ({ ...module.members[0], javascriptName }),
    );
    const source = generate({ manifest: document, library: { path: "./test.node", base: "module" } });
    assert.doesNotMatch(source, /export const (then|loadLibrary|loadEverything|class|not-valid)\b/);
    assert.match(source, /  then\(/);
  },

  "importing named functions does not open the library": async () => {
    const directory = mkdtempSync(join(tmpdir(), "rex-lazy-"));
    try {
      const source = generate({
        manifest: manifest("RexNodeFixture"),
        library: { path: "./missing.dylib", base: "module" },
        runtime: pathToFileURL(join(root, "src/index.ts")).href,
      });
      writeFileSync(join(directory, "loader.ts"), source);
      const api = await import(pathToFileURL(join(directory, "loader.ts")).href);
      assert.equal(typeof api.add, "function");
      assert.throws(() => api.add(2, 3), /missing.dylib/);
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  },

  "the loader returns typed modules that call the generated functions": async () => {
    const everything = loadEverything();
    assert.equal(everything, loadEverything());
    assert.equal(everything.add(2, 3), 5);
    assert.equal(await everything.asyncEcho("x"), "x");
    assert.equal(typeof loadCounter().current, "number");
  },

  "Clipboard's manifest generates, with package-relative paths for a host's resolver": () => {
    const source = generate({ manifest: manifest("RexAppleFixture"), library: { path: "js/native/libRexAppleFixture.dylib", base: "package" } });
    assert.match(source, /export interface ClipboardModule extends RexModule<ClipboardEvents>/);
    assert.match(source, /changed: \(event: ClipboardChange\) => void;/);
    assert.match(source, /cleared: \(\) => void;/);
    assert.match(source, /pick\(delayMs: number \| bigint, options\?: RexCallOptions\): Promise<string>;/);
    assert.match(source, /resolvePackageFile/);
    // A @RexUnion has no Node form yet: its type admits no value, so a call that passes one doesn't compile.
    assert.match(source, /export type Shape = never;/);
  },

  "with an import location, the loader opens the path the imported module exports": async () => {
    const directory = mkdtempSync(join(tmpdir(), "rex-typegen-import-"));
    try {
      const library = join(root, "__tests__/fixtures/RexNodeFixture/libRexNodeFixture.dylib");
      // What a bundler's asset import resolves to: a module whose default export is the file's location.
      writeFileSync(join(directory, "library.gen.ts"), `export default ${JSON.stringify(pathToFileURL(library).href)};\n`);
      const source = generate({
        manifest: manifest("RexNodeFixture"),
        library: { path: "./library.gen.ts", base: "import" },
        runtime: pathToFileURL(join(root, "src/index.ts")).href,
      });
      assert.match(source, /^import libraryFile from "\.\/library\.gen\.ts";$/m);
      assert.match(source, /loadRexLibrary\(libraryFile, \{/);
      assert.doesNotMatch(source, /packageRoot|fileURLToPath/);
      writeFileSync(join(directory, "loader.gen.ts"), source);
      const loader = await import(pathToFileURL(join(directory, "loader.gen.ts")).href);
      assert.equal(loader.loadEverything().add(2, 3), 5);
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  },

  "the generated types typecheck, and wrong calls do not": () => {
    const tsc = spawnSync(join(root, "node_modules/.bin/tsc"), ["-p", root], { encoding: "utf8" });
    assert.equal(tsc.status, 0, tsc.stdout + tsc.stderr);
  },

  "the generated loader loads lazily and returns typed modules": async () => {
    const everything = loadEverything();
    assert.equal(everything, loadEverything());
    const shape: Shape = everything.roundTrip({
      name: "n",
      kind: "circle",
      origin: { x: 0, y: 0 },
      corners: [],
      weight: 0,
      id: 1,
      tags: ["a"],
      attributes: {},
      payload: new Uint8Array(),
      created: 0,
    });
    assert.equal(shape.id, 1);
    assert.equal(shape.label, null);
    assert.equal(await everything.delay(1, { signal: new AbortController().signal }), 1);
    assert.equal(typeof loadCounter().current, "number");
    const sub = everything.addListener("tick", (tick) => void tick.index.toFixed());
    sub.remove();
  },
};

// Calls the compiler must refuse (checked by the tsc case above, never run).
export function wrongCalls() {
  // @ts-expect-error: named exports preserve the required parameters
  add(1);
  // @ts-expect-error: named exports preserve the options type
  asyncEcho("x", { signal: 1 });
  const e = loadEverything();
  // @ts-expect-error: a string is not an Int
  e.add("1", 2);
  // @ts-expect-error: missing argument
  e.add(1);
  // @ts-expect-error: not a Kind
  e.kind("x").toUpperCase();
  // @ts-expect-error: getters are read-only
  e.version = "2";
  // @ts-expect-error: undeclared module member
  e.nothing();
  // @ts-expect-error: the tick payload has no 'x'
  e.addListener("tick", (tick) => tick.x);
  // @ts-expect-error: a UInt64 comes back as a bigint
  const n: number = e.unsignedMax();
  return n;
}
