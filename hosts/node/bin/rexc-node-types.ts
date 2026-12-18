import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname } from "node:path";
import { generate, type Location } from "../src/typegen.ts";

export interface RexcNodeTypesOptions {
  manifest: string;
  out: string;
  library: Location;
  runtime: string;
  /** Export the modules' methods as named bindings (default true); see GenerateOptions. */
  namedExports?: boolean;
}

export async function rexcNodeTypes(options: RexcNodeTypesOptions): Promise<void> {
  if (!options.out.endsWith(".ts") || options.out.endsWith(".d.ts")) {
    throw new Error("rexc-node-types: --out must end in .ts, such as clipboard.gen.ts or -clipboard.ts");
  }
  const manifest = JSON.parse(readFileSync(options.manifest, "utf8"));
  const source = generate({ ...options, manifest, source: basename(options.manifest) });
  mkdirSync(dirname(options.out), { recursive: true });
  writeFileSync(options.out, source);
  console.log(`rexc-node-types: wrote ${options.out}`);
}
