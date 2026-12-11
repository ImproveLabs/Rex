import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname } from "node:path";
import { generate, readManifest, type Location } from "../src/typegen.ts";

export interface RexNodeTypesOptions {
  manifest: string;
  out: string;
  library: Location;
  runtime: string;
}

export async function rexNodeTypes(options: RexNodeTypesOptions): Promise<void> {
  const manifest = readManifest(JSON.parse(readFileSync(options.manifest, "utf8")));
  const source = generate({ ...options, manifest, source: basename(options.manifest) });
  mkdirSync(dirname(options.out), { recursive: true });
  writeFileSync(options.out, source);
  console.log(`rex-node-types: ${manifest.modules.map((m) => m.name).join(", ")} -> ${options.out}`);
}
