// The two config files autolinking reads: a module's `rex-module.config.json` and the app's `"rex"` key in its
// package.json (docs/AUTOLINKING.md).
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { z } from "zod";

export const MODULE_CONFIG_FILE = "rex-module.config.json";

const androidLibrarySchema = z.strictObject({
  crate: z.string().min(1),
});

export const moduleConfigSchema = z.strictObject({
  $schema: z.string().optional(),
  crate: z.string().min(1).optional(),
  start: z.string().regex(/^[A-Za-z_][A-Za-z0-9_]*(::[A-Za-z_][A-Za-z0-9_]*)*$/).optional(),
  android: z
    .strictObject({
      project: z.string().min(1),
      libraries: z.array(androidLibrarySchema).optional(),
    })
    .optional(),
  apple: z.strictObject({ podspec: z.string().min(1) }).optional(),
});
export type ModuleConfig = z.infer<typeof moduleConfigSchema>;

export const appConfigSchema = z.strictObject({
  autolinking: z
    .strictObject({
      exclude: z.array(z.string()).default([]),
      localModules: z.string().default("modules"),
    })
    .default({ exclude: [], localModules: "modules" }),
  link: z
    .strictObject({
      /** When set, this app crate is the shipped cdylib/staticlib; the generated link crate is an rlib. */
      owner: z.string().min(1).optional(),
      library: z.string().regex(/^[a-z_][a-z0-9_]*$/).default("rex_app"),
      crates: z.array(z.string()).default([]),
      dir: z.string().default(".rex/link"),
      autoStart: z.boolean().default(true),
    })
    .default({ library: "rex_app", crates: [], dir: ".rex/link", autoStart: true }),
});
export type AppConfig = z.infer<typeof appConfigSchema>;

export class ConfigError extends Error {
  override name = "ConfigError";
}

function parse<T>(schema: z.ZodType<T>, value: unknown, place: string): T {
  const result = schema.safeParse(value);
  if (!result.success) throw new ConfigError(`${place}: ${z.prettifyError(result.error)}`);
  return result.data;
}

export function readJson(path: string): unknown {
  try {
    return JSON.parse(readFileSync(path, "utf8"));
  } catch (error) {
    throw new ConfigError(`${path}: ${(error as Error).message}`);
  }
}

/** The module config at a package root, or `undefined` when the package is not a Rex module. */
export function readModuleConfig(packageRoot: string): ModuleConfig | undefined {
  const path = join(packageRoot, MODULE_CONFIG_FILE);
  if (!existsSync(path)) return undefined;
  return parse(moduleConfigSchema, readJson(path), path);
}

export function readAppConfig(projectRoot: string): AppConfig {
  const path = join(projectRoot, "package.json");
  const pkg = readJson(path) as { rex?: unknown };
  return parse(appConfigSchema, pkg.rex ?? {}, `${path} "rex"`);
}
