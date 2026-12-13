import type { AdderModule } from "./Adder.gen.ts";

declare const adder: AdderModule;

adder.bumpFromJs();
// @ts-expect-error Rust-only member
adder.bumpFromRust(1);