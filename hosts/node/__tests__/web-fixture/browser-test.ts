import { rexWebReady } from "../../src/web/index.ts";
import { WebFixture } from "./web-fixture.web.ts";
import { WebFixturePlatform } from "./platform.ts";

const glueUrl = new URL("./.rex/web/rex_link.js", import.meta.url).href;

document.body.dataset.result = "pending";
try {
  await rexWebReady({ glueUrl, platform: WebFixturePlatform });
  if (WebFixture.add(1, 2) !== 3) throw new Error("add failed");
  if (WebFixture.echo("ok") !== "ok") throw new Error("echo failed");
  document.body.dataset.result = "ok";
} catch (error) {
  document.body.dataset.result = `error:${error}`;
}