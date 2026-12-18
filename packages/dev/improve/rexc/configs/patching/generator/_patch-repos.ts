#!/usr/bin/env bun
/** `vpx _patch-repos`: writes `repos.gen/<repo>`, each upstream repository with Rexc's codemods applied. */
import { runMain } from "@-/com.npmjs.citty-universal";
import { patchReposCommand } from "#patch-repos-command";

await runMain(patchReposCommand);
