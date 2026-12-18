// Mirror the Rust fixture's generated TypeScript for the NodeNext host tests.
// Keep the same runtime instance as the test driver and use explicit TS extensions.
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const source = join(import.meta.dirname, "../../../crates/rexc-web-fixture/generated/typescript");
const destination = join(import.meta.dirname, "../__tests__/web-fixture/stubs/typescript");

export function* webStubs() {
  for (const name of readdirSync(source).filter((file) => file.endsWith(".ts"))) {
    const text = readFileSync(join(source, name), "utf8")
      .replaceAll('"@improvelabs/rexc/web"', '"../../../../src/web/index.ts"')
      .replaceAll(/"\.\/([\w]+)\.gen"/g, '"./$1.gen.ts"');
    yield { path: join(destination, name), text };
  }
}

if (import.meta.main) {
  for (const { path, text } of webStubs()) writeFileSync(path, text);
}
