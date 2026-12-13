// `rex new`: a module package with Rust, Kotlin, Swift and TypeScript halves, from templates/module.
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { cargoConfig } from "./link.ts";
import type { RexPaths } from "./paths.ts";

export interface NewModuleOptions {
  /** The package directory to create. */
  dir: string;
  /** The npm package name (default: the directory's name). */
  name?: string;
  /** The module's name in PascalCase (default: from the package name). */
  module?: string;
  /** The Kotlin package (default: `rex.modules.<name>`). */
  kotlinPackage?: string;
}

const pascal = (name: string) =>
  name
    .replace(/^@[^/]+\//, "")
    .split(/[^A-Za-z0-9]+/)
    .filter(Boolean)
    .map((part) => part[0]!.toUpperCase() + part.slice(1))
    .join("");

export function newModule(rex: RexPaths, options: NewModuleOptions): string[] {
  const dir = resolve(options.dir);
  if (existsSync(dir) && readdirSync(dir).length > 0) throw new Error(`${dir} exists and is not empty`);
  const name = options.name ?? basename(dir);
  if (!/^(@[a-z0-9-~][a-z0-9-._~]*\/)?[a-z0-9-~][a-z0-9-._~]*$/.test(name)) throw new Error(`${name} is not an npm package name`);
  const module = options.module ?? pascal(name);
  if (!/^[A-Z][A-Za-z0-9]*$/.test(module)) throw new Error(`${module} is not a PascalCase module name`);
  const crate = name.replace(/^@[^/]+\//, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  const kotlinPackage = options.kotlinPackage ?? `rex.modules.${crate.replaceAll("-", "")}`;
  if (!/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$/.test(kotlinPackage)) throw new Error(`${kotlinPackage} is not a Kotlin package`);

  const tokens: Record<string, string> = {
    __NPM_NAME__: name,
    __MODULE__: module,
    __CRATE__: crate,
    __KOTLIN_PACKAGE__: kotlinPackage,
    __KOTLIN_PATH__: kotlinPackage.replaceAll(".", "/"),
    __REX_VERSION__: rex.version,
  };
  const fill = (text: string) => text.replace(/__[A-Z_]+__/g, (token) => tokens[token] ?? token);

  const written: string[] = [];
  const write = (path: string, contents: string) => {
    mkdirSync(join(path, ".."), { recursive: true });
    writeFileSync(path, contents);
    written.push(path);
  };
  const copy = (from: string, to: string) => {
    for (const entry of readdirSync(from)) {
      const source = join(from, entry);
      const target = join(to, fill(entry));
      if (statSync(source).isDirectory()) copy(source, target);
      else write(target, fill(readFileSync(source, "utf8")));
    }
  };
  copy(join(rex.templates, "module"), dir);
  write(join(dir, ".cargo", "config.toml"), cargoConfig());
  write(join(dir, ".gitignore"), "node_modules/\ncrates/target/\ncrates/Cargo.lock\n");
  return written;
}
