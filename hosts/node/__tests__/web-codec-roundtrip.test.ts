import { describe, expect, test } from "bun:test";
import { rexcWebReady } from "../src/web/index.ts";
import { WebRust } from "./web-fixture/stubs/typescript/WebRust.gen.web.ts";
import { WebFixturePlatform } from "./web-fixture/platform.ts";

const glueUrl = new URL("./web-fixture/.rexc/web/rexc_link.js", import.meta.url).href;

describe("wasm scalar wire (Rust ↔ JS)", () => {
  test("every width round-trips through WebRust echo helpers", async () => {
    await rexcWebReady({ glueUrl, platform: WebFixturePlatform });

    expect(WebRust.echoU8(255)).toBe(255);
    expect(WebRust.echoU16(65_535)).toBe(65_535);
    expect(WebRust.echoU32(4_294_967_295)).toBe(4_294_967_295);
    expect(WebRust.echoU64(0n)).toBe(0n);
    expect(WebRust.echoU64(BigInt("9223372036854775808"))).toBe(9_223_372_036_854_775_808n);
    expect(WebRust.echoU64(18_446_744_073_709_551_615n)).toBe(18_446_744_073_709_551_615n);
    expect(WebRust.echoI16(-32_768)).toBe(-32_768);

    const safe = 2 ** 53 - 1;
    for (const value of [0, -1, safe, -safe, 2 ** 53]) {
      expect(WebRust.echoI64(value)).toBe(value);
    }
    const expectArg = (fn: () => unknown, ...parts: string[]) => {
      try {
        fn();
        throw new Error("expected throw");
      } catch (error) {
        const err = error as { code?: string; message?: string };
        expect(err.code).toBe("ERR_REXC_ARGUMENT");
        for (const part of parts) expect(String(err.message)).toContain(part);
      }
    };
    expectArg(() => WebRust.echoI64(2 ** 63), "i64");
    expectArg(() => WebRust.echoI64(1.5), "i64", "1.5");
    expectArg(
      () => (WebRust as unknown as { echoI64(value: bigint): number }).echoI64(0n),
      "i64",
      "bigint",
    );

    expect(WebRust.echoF32(0.25)).toBeCloseTo(0.25);
    expect(WebRust.echoF64(Math.PI)).toBe(Math.PI);

    const date = new Date(1500);
    const roundDate = WebRust.echoDate(date);
    expect(roundDate.getTime()).toBe(date.getTime());

    expect(WebRust.echoString("Rexc")).toBe("Rexc");
    expect(WebRust.echoString("😀")).toBe("😀");
    expect(WebRust.echoString("héllo ✓")).toBe("héllo ✓");
  });
});