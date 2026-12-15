// `node --test`: the Rust-module cases (rust-cases.ts) under Node.
import { test } from "node:test";
import { cases } from "./rust-cases.ts";

for (const [name, run] of Object.entries(cases)) test(name, { timeout: 300_000 }, run);
