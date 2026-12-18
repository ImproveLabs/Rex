import { defineCommand } from "@-/com.npmjs.citty-universal";
import { patchRepos } from "#patch-repos";

/** `vpx _patch-repos [repo …] [--force]` */
export const patchReposCommand = defineCommand({
  meta: {
    name: "_patch-repos",
    description: "Write repos.gen/<repo>: each submodule in repos/ with Rexc's codemods applied.",
  },
  args: {
    force: {
      type: "boolean",
      description: "Rewrite a patched repository even when its commit and codemods are unchanged",
    },
    repos: {
      type: "positional",
      required: false,
      description: "Repositories in repos/ to patch (default: all of them)",
    },
  },
  async run({ args }) {
    try {
      await patchRepos({ selectors: args._, force: args.force === true });
    } catch (error) {
      console.error(error instanceof Error ? error.message : error);
      process.exitCode = 1;
    }
  },
});
