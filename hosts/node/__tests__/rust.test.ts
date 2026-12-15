// `bun test`: the Rust-module cases (rust-cases.ts) under Bun.
import { test } from "bun:test";
import { cases } from "./rust-cases.ts";

for (const [name, run] of Object.entries(cases)) test(name, run, 300_000);
