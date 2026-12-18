// Rexc's Node half beside a NodeSwift add-on: a package with its own `CNodeAPI` module (node-swift's name) that also
// depends on RexcNodeAPI must build. It did not while Rexc's C module was also named CNodeAPI.
import { expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { join } from "node:path";

test("a package with node-swift's CNodeAPI module builds beside RexcNodeAPI", () => {
  const result = spawnSync("swift", ["build", "--target", "Both"], { cwd: join(import.meta.dirname, "../fixture-names"), encoding: "utf8" });
  expect(result.status, result.stdout + result.stderr).toBe(0);
}, 600_000);
