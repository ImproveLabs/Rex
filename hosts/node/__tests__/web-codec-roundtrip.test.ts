import { describe, expect, test } from "bun:test";
import { Reader, Writer } from "../src/web/codec.ts";

/** Little-endian hex from Rust `Writer` (crates/rex/src/codec.rs, wasm/Android wire). */
const GOLDEN: Record<string, string> = {
  i32_1: "01000000",
  i8_neg2: "fe",
  u64_max: "ffffffffffffffff",
  f32_quarter: "0000803e",
  date_1_5: "000000000000f83f",
  str_ascii: "03000000526578",
  str_emoji: "feffffff3dd800de",
};

function hex(bytes: Uint8Array) {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

describe("expo codec (web)", () => {
  test("scalar widths and string utf-16 code units match Rust", () => {
    const w1 = new Writer();
    w1.writeI32(1);
    expect(hex(w1.toUint8Array())).toBe(GOLDEN.i32_1);

    const w8 = new Writer();
    w8.writeI8(-2);
    expect(hex(w8.toUint8Array())).toBe(GOLDEN.i8_neg2);

    const wu = new Writer();
    wu.writeU64(0xffff_ffff_ffff_ffffn);
    expect(hex(wu.toUint8Array())).toBe(GOLDEN.u64_max);

    const wf = new Writer();
    wf.writeF32(0.25);
    expect(hex(wf.toUint8Array())).toBe(GOLDEN.f32_quarter);

    const wd = new Writer();
    wd.writeDate(new Date(1500));
    expect(hex(wd.toUint8Array())).toBe(GOLDEN.date_1_5);

    const ws = new Writer();
    ws.writeString("Rex");
    expect(hex(ws.toUint8Array())).toBe(GOLDEN.str_ascii);

    const we = new Writer();
    we.writeString("😀");
    expect(hex(we.toUint8Array())).toBe(GOLDEN.str_emoji);
    expect(new Reader(we.toUint8Array()).readString()).toBe("😀");

    const ww = new Writer();
    ww.writeString("héllo ✓");
    expect(new Reader(ww.toUint8Array()).readString()).toBe("héllo ✓");
  });
});