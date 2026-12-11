import { defineCommand } from "citty-universal";
import { rexNodeTypes } from "./rex-node-types.ts";

export const rexNodeTypesCommand = defineCommand({
  meta: {
    name: "rex-node-types",
    description: "Generate TypeScript types and a lazy loader for a Rex library from its manifest",
  },
  args: {
    manifest: { type: "positional", required: true, description: "The manifest rex-apple-scan wrote (scan-exports JSON)" },
    out: { type: "string", required: true, description: "The .ts file to write" },
    library: { type: "string", required: true, description: "Where the loader finds the library" },
    relative: {
      type: "string",
      default: "package",
      description: "What the library path is relative to: 'package' (the package root, or the host's import.meta.resolvePackageFile) or 'module' (the generated file)",
    },
    runtime: { type: "string", default: "@improvelabs/rex", description: "The runtime's import specifier" },
  },
  async run({ args }) {
    const base = args.relative;
    if (base !== "package" && base !== "module") {
      console.error(`rex-node-types: --relative must be 'package' or 'module', not '${base}'`);
      process.exitCode = 2;
      return;
    }
    await rexNodeTypes({ manifest: args.manifest, out: args.out, library: { path: args.library, base }, runtime: args.runtime });
  },
});
