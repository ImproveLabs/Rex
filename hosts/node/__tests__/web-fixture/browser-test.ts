import { rexWebReady } from "../../src/web/index.ts";
import { WebFixture } from "./web-fixture.web.ts";
import { WebRust } from "./web-rust.web.ts";
import { WebFixturePlatform } from "./platform.ts";

const glueUrl = new URL("./.rex/web/rex_link.js", import.meta.url).href;

document.body.dataset.result = "pending";
try {
  await rexWebReady({ glueUrl, platform: WebFixturePlatform });
  if (WebFixture.add(1, 2) !== 3) throw new Error("add failed");
  if (WebFixture.echo("ok") !== "ok") throw new Error("echo failed");
  if (WebRust.combine(10, 1) !== 11) throw new Error("webrust combine failed");
  if (WebRust.greet("browser") !== "hello, browser") throw new Error("webrust greet failed");
  document.body.dataset.result = "ok";
} catch (error) {
  document.body.dataset.result = `error:${error}`;
}