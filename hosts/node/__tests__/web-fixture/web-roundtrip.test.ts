import { describe, expect, test } from "bun:test";
import { rexWebReady, rexWebClosureTableSize } from "../../src/web/index.ts";
import { RexWebHost } from "../../src/web/host.ts";
import { Writer } from "../../src/web/codec.ts";
import { WebFixture } from "./stubs/typescript/WebFixture.gen.web.ts";
import { WebRust } from "./stubs/typescript/WebRust.gen.web.ts";
import { WEB_FIXTURE_VERSION } from "./stubs/typescript/constants.gen.ts";
import { WebFixturePlatform } from "./platform.ts";

const glueUrl = new URL("./.rex/web/rex_link.js", import.meta.url).href;

describe("rex web wasm", () => {
  test("round-trips through wasm and the web platform half", async () => {
    await rexWebReady({ glueUrl, platform: WebFixturePlatform });
    expect(WEB_FIXTURE_VERSION).toBe(7);
    expect(WebFixture.add(2, 3)).toBe(5);
    expect(WebFixture.echo("hi")).toBe("hi");
    expect([...WebFixture.reversed(new Uint8Array([1, 2, 3]))]).toEqual([3, 2, 1]);
    expect(WebFixture.maybe(null)).toBeNull();
    expect(WebFixture.maybe(7)).toBe(7);
    expect(WebFixture.sorted([3, 1, 2])).toEqual([1, 2, 3]);
    expect(WebFixture.flip(true)).toBe(false);
    expect(WebFixture.label).toBe("web-fixture");
    expect(await WebFixture.delayed(5)).toBe(5);
    await expect(WebFixture.delayed(-1)).rejects.toThrow("delayed rejected");
    expect(WebFixture.runCallback((n) => n * 10)).toBe(20);
    const touch = new Uint8Array([1, 2]);
    expect(WebFixture.touchBuffer(touch)).toBe(9);
    expect(touch[0]).toBe(9);
    const closuresBefore = rexWebClosureTableSize();
    expect(WebFixture.runCallback((n) => n * 10)).toBe(20);
    expect(rexWebClosureTableSize()).toBe(closuresBefore);
    WebFixture.caption = "set-on-web";
    expect(WebFixture.caption).toBe("set-on-web");
    await expect(WebFixture.echoDelayed("async-args")).resolves.toBe("async-args");
    try {
      RexWebHost.rex_web_platform_invoke("Missing", "nope", new Uint8Array(0));
      throw new Error("expected throw");
    } catch (error) {
      expect((error as { code?: string }).code).toBe("ERR_REX_UNSUPPORTED_PLATFORM");
    }
    const events: number[] = [];
    const sub = WebFixture.addListener("tick", (n) => events.push(n));
    const tickBytes = new Writer();
    tickBytes.writeI32(4);
    RexWebHost.rex_web_deliver_event("WebFixture", "tick", tickBytes.toUint8Array());
    expect(events).toEqual([4]);
    WebRust.emitFixtureTick(9);
    expect(events).toEqual([4, 9]);
    sub.remove();
    const afterRemove = new Writer();
    afterRemove.writeI32(1);
    RexWebHost.rex_web_deliver_event("WebFixture", "tick", afterRemove.toUint8Array());
    expect(events).toEqual([4, 9]);
    expect(WebRust.combine(40, 2)).toBe(42);
    expect(WebRust.greet("wasm")).toBe("hello, wasm");
    expect(WebRust.translate({ x: 1, y: 2 }, 3, 4)).toEqual({ x: 4, y: 6 });
    expect(WebRust.axisName("horizontal")).toBe("horizontal");
    expect(WebRust.applyStep(10, { type: "by", delta: 5 })).toBe(15);
    expect(WebRust.applyStep(7, { type: "idle" })).toBe(7);
    const counter = WebRust.makeCounter(3);
    expect(counter.value).toBe(3);
    expect(counter.bump()).toBe(4);
    counter.dispose();
  });
});