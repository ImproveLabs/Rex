#!/usr/bin/env bun
import { runMain } from "citty-universal";
import { rexcNodeTypesCommand } from "./rexc-node-types-command.ts";

await runMain(rexcNodeTypesCommand);
