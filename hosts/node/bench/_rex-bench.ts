#!/usr/bin/env bun
import { runMain } from "citty-universal";
import { rexBenchCommand } from "./rex-bench-command.ts";

await runMain(rexBenchCommand);
