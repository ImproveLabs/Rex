import { describe, expect, test } from "bun:test";
import { rexWebReady } from "../src/web/index.ts";
import { WebRust } from "./web-fixture/stubs/typescript/WebRust.gen.web.ts";
import { WebFixturePlatform } from "./web-fixture/platform.ts";

const glueUrl = new URL("./web-fixture/.rex/web/rex_link.js", import.meta.url).href;

describe("wasm scalar wire (Rust ↔ JS)", () => {
  test("every width round-trips through WebRust echo helpers", async () => {
    await rexWebReady({ glueUrl, platform: WebFixturePlatform });

    expect(WebRust.echoU8(255)).toBe(255);
    expect(WebRust.echoU16(65_535)).toBe(65_535);
    expect(WebRust.echoU32(4_294_967_295)).toBe(4_294_967_295);
    expect(WebRust.echoU64(0n)).toBe(0n);
    expect(WebRust.echoU64(BigInt("9223372036854775808"))).toBe(9_223_372_036_854_775_808n);
    expect(WebRust.echoU64(18_446_744_073_709_551_615n)).toBe(18_446_744_073_709_551_615n);
    expect(WebRust.echoI16(-32_768)).toBe(-32_768);

    const i64 = 9_007_199_254_740_991n;
    expect(WebRust.echoI64(i64)).toBe(i64);

    expect(WebRust.echoF32(0.25)).toBeCloseTo(0.25);
    expect(WebRust.echoF64(Math.PI)).toBe(Math.PI);

    const date = new Date(1500);
    const roundDate = WebRust.echoDate(date);
    expect(roundDate.getTime()).toBe(date.getTime());

    expect(WebRust.echoString("Rex")).toBe("Rex");
    expect(WebRust.echoString("😀")).toBe("😀");
    expect(WebRust.echoString("héllo ✓")).toBe("héllo ✓");
  });
});