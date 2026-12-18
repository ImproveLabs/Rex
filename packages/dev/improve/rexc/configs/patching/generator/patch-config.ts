/**
 * A codemod package (`codemods/<name>/`): `codemod.ts`, the jssg transform, and `patch.json`, which names the
 * repository in `repos/` it patches and the files it edits:
 *
 * ```json
 * { "repo": "expo-modules-macros", "bundles": [{ "path": "Package.swift", "language": "swift" }] }
 * ```
 *
 * Several codemod packages may patch one repository; no two may edit the same file.
 */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";

/** A file the codemod edits, relative to the repository root, and the tree-sitter language jssg parses it as. */
export interface PatchBundle {
  path: string;
  language: string;
}

export interface PatchConfig {
  repo: string;
  bundles: PatchBundle[];
}

export interface CodemodPackage {
  name: string;
  directory: string;
  codemod: string;
  config: PatchConfig;
}

export const CODEMODS = path.resolve(import.meta.dir, "..", "codemods");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Parses `patch.json`, naming the first problem. */
export function parsePatchConfig(raw: string, configPath: string): PatchConfig {
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new Error(`Invalid JSON in ${configPath}`);
  }
  if (!isRecord(parsed) || typeof parsed.repo !== "string" || !Array.isArray(parsed.bundles)) {
    throw new Error(`Invalid ${configPath}: expected { repo, bundles }`);
  }
  const bundles = parsed.bundles.map((bundle): PatchBundle => {
    if (
      isRecord(bundle) &&
      typeof bundle.path === "string" &&
      typeof bundle.language === "string"
    ) {
      return { path: bundle.path, language: bundle.language };
    }
    throw new Error(
      `Invalid bundle in ${configPath}: expected { path, language }, got ${JSON.stringify(bundle)}`,
    );
  });
  if (bundles.length === 0) throw new Error(`${configPath} declares no bundles`);
  return { repo: parsed.repo, bundles };
}

export function discoverCodemods(directory = CODEMODS): CodemodPackage[] {
  const found: CodemodPackage[] = [];
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const packageDirectory = path.join(directory, entry.name);
    const configPath = path.join(packageDirectory, "patch.json");
    const codemod = path.join(packageDirectory, "codemod.ts");
    if (!existsSync(configPath) || !existsSync(codemod)) continue;
    const config = parsePatchConfig(readFileSync(configPath, "utf8"), configPath);
    found.push({ name: entry.name, directory: packageDirectory, codemod, config });
  }
  const owners = new Map<string, string>();
  for (const pkg of found) {
    for (const bundle of pkg.config.bundles) {
      const key = `${pkg.config.repo}/${bundle.path}`;
      const owner = owners.get(key);
      if (owner !== undefined) throw new Error(`${key} is edited by both ${owner} and ${pkg.name}`);
      owners.set(key, pkg.name);
    }
  }
  return found.sort((a, b) => a.name.localeCompare(b.name));
}
