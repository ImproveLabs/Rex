import { defineCommand } from "citty-universal";
import { rexNodeTypes } from "./rex-node-types.ts";

export const rexNodeTypesCommand = defineCommand({
  meta: {
    name: "rex-node-types",
    description: "Generate TypeScript types and named functions for a Rex library from its manifest",
  },
  args: {
    manifest: { type: "positional", required: true, description: "The generated/rex.json manifest from rex-codegen" },
    out: { type: "string", required: true, description: "The .ts file to write, such as clipboard.gen.ts" },
    library: { type: "string", required: true, description: "Where the loader finds the library" },
    relative: {
      type: "string",
      default: "package",
      description: "What the library path is relative to: 'package' (the package root, or the host's import.meta.resolvePackageFile), 'module' (the generated file), or 'import' (--library is a module specifier whose default export is the path, as a bundler's asset import)",
    },
    runtime: { type: "string", default: "@improvelabs/rexc", description: "The runtime's import specifier" },
    "named-exports": {
      type: "boolean",
      default: true,
      description: "Export the modules' methods as named bindings, which opens the library when the file is imported (--no-named-exports: only the loadX() accessors, which open it on first use)",
    },
  },
  async run({ args }) {
    const base = args.relative;
    if (base !== "package" && base !== "module" && base !== "import") {
      console.error(`rex-node-types: --relative must be 'package', 'module' or 'import', not '${base}'`);
      process.exitCode = 2;
      return;
    }
    await rexNodeTypes({
      manifest: args.manifest,
      out: args.out,
      library: { path: args.library, base },
      runtime: args.runtime,
      namedExports: args["named-exports"],
    });
  },
});
