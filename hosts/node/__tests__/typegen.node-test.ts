// `node --test`: the generator's cases (typegen.cases.ts) under Node.
import { test } from "node:test";
import { cases } from "./typegen.cases.ts";

for (const [name, run] of Object.entries(cases)) test(name, { timeout: 60_000 }, run);
