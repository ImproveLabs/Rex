// `node --test`: the shared cases (cases.ts) under Node.
import { test } from "node:test";
import { cases } from "./cases.ts";

for (const [name, run] of Object.entries(cases)) test(name, { timeout: 60_000 }, run);
