#!/usr/bin/env bun
import { runMain } from "citty-universal";
import { rexcBenchCommand } from "./rexc-bench-command.ts";

await runMain(rexcBenchCommand);
