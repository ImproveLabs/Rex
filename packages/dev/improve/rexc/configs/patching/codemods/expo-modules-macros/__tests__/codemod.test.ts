/**
 * The codemod on the commit checked out in `repos/expo-modules-macros` makes exactly the diff in `expected.patch`,
 * and a second run changes nothing. After a deliberate change, rewrite it with
 * `REXC_UPDATE_EXPECTED=1 bun test packages/dev/improve/rexc/configs/patching/codemods/expo-modules-macros`.
 */
import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  REPOS,
  codemodDiff,
  git,
  runCodemod,
} from "@-/dev.improve.rexc.configs.patching.generator";

const PACKAGE = path.join(import.meta.dir, "..");
const EXPECTED = path.join(import.meta.dir, "expected.patch");

test("the codemod makes the expected diff to upstream, and a second run changes nothing", () => {
  const diff = codemodDiff({ directory: PACKAGE });
  if (process.env.REXC_UPDATE_EXPECTED === "1") writeFileSync(EXPECTED, diff);
  expect(diff).toBe(readFileSync(EXPECTED, "utf8"));
  expect(codemodDiff({ directory: PACKAGE, twice: true })).toBe(diff);
}, 60_000);

test("a file whose anchor drifted fails the codemod, naming the file and the text", () => {
  const directory = mkdtempSync(path.join(tmpdir(), "rexc-expo-modules-macros-drift-"));
  try {
    const file = "apple/Sources/ExpoModulesCLI/Core/Detection.swift";
    const target = path.join(directory, file);
    mkdirSync(path.dirname(target), { recursive: true });
    const upstream = git(["show", `HEAD:${file}`], path.join(REPOS, "expo-modules-macros"));
    writeFileSync(target, upstream.replace(`  case viewState = "ViewState"\n`, ""));
    expect(() => runCodemod(path.join(PACKAGE, "codemod.ts"), target, "swift")).toThrow(
      /Detection\.swift: in class_declaration "enum[\s│]+DetectedMacro:": expected 1 of "  case viewState/,
    );
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 60_000);
