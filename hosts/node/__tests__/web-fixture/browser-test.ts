import { rexcWebReady, RexcWebHost } from "../../src/web/index.ts";
import { WebFixture } from "./stubs/typescript/WebFixture.gen.web.ts";
import { WorkspaceShell } from "./stubs/typescript/WorkspaceShell.gen.web.ts";
import { WebRust } from "./stubs/typescript/WebRust.gen.web.ts";
import { WEB_FIXTURE_VERSION } from "./stubs/typescript/constants.gen.ts";
import { WebFixturePlatform } from "./platform.ts";

const glueUrl = new URL("./.rexc/web/rexc_link.js", import.meta.url).href;

function fail(message: string): never {
  throw new Error(message);
}

document.body.dataset.result = "pending";
try {
  await rexcWebReady({ glueUrl, platform: WebFixturePlatform });
  if (WEB_FIXTURE_VERSION !== 7) fail("constant");
  if (WebFixture.add(1, 2) !== 3) fail("add");
  if (WebFixture.echo("ok") !== "ok") fail("echo");
  if ([...WebFixture.reversed(new Uint8Array([1, 2]))].join() !== "2,1") fail("bytes");
  if (WebFixture.maybe(null) !== null || WebFixture.maybe(3) !== 3) fail("optional");
  if (WebFixture.touchBuffer(new Uint8Array([1])) !== 9) fail("rexcbuffer");
  if (await WebFixture.delayed(2) !== 2) fail("delayed resolve");
  try {
    await WebFixture.delayed(-1);
    fail("delayed reject missing");
  } catch {
    /* expected */
  }
  if (WebFixture.runCallback((n) => n + 1) !== 3) fail("closure to rust");

  const events: number[] = [];
  const sub = WebFixture.addListener("tick", (n) => events.push(n));
  RexcWebHost.rexc_web_deliver_event("WebFixture", "tick", 4);
  WebRust.emitFixtureTick(9);
  if (events.join() !== "4,9") fail(`events got ${events.join()}`);
  sub.remove();
  RexcWebHost.rexc_web_deliver_event("WebFixture", "tick", 1);
  if (events.join() !== "4,9") fail("listener remove");

  if (WebRust.combine(10, 1) !== 11) fail("webrust combine");
  if (WebRust.greet("browser") !== "hello, browser") fail("webrust greet");
  if (WebRust.translate({ x: 0, y: 0 }, 1, 1).x !== 1) fail("webrust translate");
  if (WebRust.applyStep(1, { type: "by", delta: 1 }) !== 2) fail("webrust step by");
  if (WebRust.applyStep(7, { type: "idle" }) !== 7) fail("webrust step idle");
  const owner = WorkspaceShell.extensionUsage().sample;
  if (!owner || !(owner.bytes instanceof Uint8Array) || await WorkspaceShell.delayedOwner(owner) !== "Rexc") {
    fail("async record");
  }
  const counter = WebRust.makeCounter(1);
  if (counter.value !== 1 || counter.bump() !== 2) fail("object");
  if (typeof counter[Symbol.dispose] !== "function") fail("symbol dispose");
  counter.dispose();
  document.body.dataset.result = "ok";
} catch (error) {
  document.body.dataset.result = `error:${error}`;
}