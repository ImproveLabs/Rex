import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import { rexWebReady } from "../src/web/index.ts";
import { WebFixture } from "./web-fixture/web-fixture.web.ts";
import { WebRust } from "./web-fixture/web-rust.web.ts";
import { WebFixturePlatform } from "./web-fixture/platform.ts";

const fixtureRoot = join(import.meta.dir, "web-fixture");
const glueUrl = new URL("./web-fixture/.rex/web/rex_link.js", import.meta.url).href;

describe("rex web wasm", () => {
  test("round-trips through wasm and the web platform half", async () => {
    await rexWebReady({ glueUrl, platform: WebFixturePlatform });
    expect(WebFixture.add(2, 3)).toBe(5);
    expect(WebFixture.echo("hi")).toBe("hi");
    expect([...WebFixture.reversed(new Uint8Array([1, 2, 3]))]).toEqual([3, 2, 1]);
    expect(WebFixture.maybe(null)).toBeNull();
    expect(WebFixture.maybe(7)).toBe(7);
    expect(WebFixture.sorted([3, 1, 2])).toEqual([1, 2, 3]);
    expect(WebFixture.flip(true)).toBe(false);
    expect(WebFixture.label).toBe("web-fixture");
    expect(WebRust.combine(40, 2)).toBe(42);
    expect(WebRust.greet("wasm")).toBe("hello, wasm");
    expect(WebRust.translate({ x: 1, y: 2 }, 3, 4)).toEqual({ x: 4, y: 6 });
    expect(WebRust.axisName("horizontal")).toBe("horizontal");
    expect(WebRust.applyStep(10, { type: "by", delta: 5 })).toBe(15);
    expect(WebRust.applyStep(7, { type: "idle" })).toBe(7);
  });
});