#!/usr/bin/env bun
// Builds the two test libraries and writes each beside its manifest in `__tests__/fixtures/`: the host's own fixture
// (`fixture/`, target RexNodeFixture: every type and path) and rex-apple's Rust end-to-end fixture built again with its
// Node half (`fixture/`, target RexAppleFixtureNode: the Clipboard module). Two libraries, each with its own copy of
// RexCore.
import { $ } from "bun";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const rexApple = join(root, "../../rex-apple");
const out = join(root, "__tests__/fixtures");
mkdirSync(out, { recursive: true });

await $`swift build -c release --product rex-apple-scan`.cwd(rexApple);
await $`swift build -c release`.cwd(join(root, "fixture"));
const scan = join(rexApple, ".build/release/rex-apple-scan");
const build = join(root, "fixture/.build/release");

for (const [name, product, sources] of [
  ["RexNodeFixture", "RexNodeFixture", join(root, "fixture/Sources/RexNodeFixture")],
  ["RexAppleFixture", "RexAppleFixtureNode", join(rexApple, "Sources/RexAppleFixture")],
] as const) {
  await $`cp ${join(build, `lib${product}.dylib`)} ${join(out, `lib${name}.dylib`)}`;
  await Bun.write(join(out, `lib${name}.rex.json`), await $`${scan} ${sources}`.text());
  console.log(`fixture ${name}`);
}
