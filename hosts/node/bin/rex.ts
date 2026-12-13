#!/usr/bin/env node
import { runMain } from "citty-universal";
import { rexCommand, runCargo } from "./rex-command.ts";

if (process.argv[2] === "cargo") {
  const status = runCargo(process.argv.slice(3));
  if (status !== 0) process.exit(status);
} else {
  await runMain(rexCommand);
}
