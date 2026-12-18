#!/usr/bin/env bun
// Builds the two test libraries and writes each beside its manifest in `__tests__/fixtures/`: the host's own fixture
// (`fixture/`, target RexNodeFixture: every type and path) and rex-apple's Rust end-to-end fixture built again with its
// Node half (`fixture/`, target RexAppleFixtureNode: the Clipboard module). Two libraries, each with its own copy of
// RexCore.
import { $ } from "bun";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const crates = join(root, "../../crates");
const out = join(root, "__tests__/fixtures");
await $`swift build -c release`.cwd(join(root, "fixture"));
const build = join(root, "fixture/.build/release");

for (const [name, product, crate] of [
  ["RexNodeFixture", "RexNodeFixture", join(root, "fixture/crates/rex-node-fixture")],
  ["RexAppleFixture", "RexAppleFixtureNode", join(crates, "rex-apple-fixture")],
] as const) {
  const destination = join(out, name);
  mkdirSync(destination, { recursive: true });
  await $`cargo run -q -p rexc-codegen --bin rex-codegen -- check --manifest-path ${join(crate, "Cargo.toml")}`.cwd(crates);
  await $`cp ${join(build, `lib${product}.dylib`)} ${join(destination, `lib${name}.dylib`)}`;
  await $`cp ${join(crate, "generated/rex.json")} ${join(destination, "rex.json")}`;
  console.log(`fixture ${name}`);
}
