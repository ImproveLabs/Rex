import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname } from "node:path";
import { generate, type Location } from "../src/typegen.ts";

export interface RexNodeTypesOptions {
  manifest: string;
  out: string;
  library: Location;
  runtime: string;
}

export async function rexNodeTypes(options: RexNodeTypesOptions): Promise<void> {
  if (!options.out.endsWith(".gen.ts")) {
    throw new Error("rex-node-types: --out must end in .gen.ts");
  }
  const manifest = JSON.parse(readFileSync(options.manifest, "utf8"));
  const source = generate({ ...options, manifest, source: basename(options.manifest) });
  mkdirSync(dirname(options.out), { recursive: true });
  writeFileSync(options.out, source);
  console.log(`rex-node-types: wrote ${options.out}`);
}
