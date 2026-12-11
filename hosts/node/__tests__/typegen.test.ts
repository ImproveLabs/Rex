// `bun test`: the generator's cases (typegen.cases.ts) under Bun.
import { test } from "bun:test";
import { cases } from "./typegen.cases.ts";

for (const [name, run] of Object.entries(cases)) test(name, run, 60_000);
