// Generates, from a library's Rex manifest (`rex-apple-scan`: Expo's scan-exports with Rex's `rex` blocks), one
// TypeScript file per library: the types of its records, enums, modules and events as the host maps them
// (README.md, "Types"), and a lazy loader per module, so a handler writes `import { loadClipboard } from "#/rex/clipboard"`
// and gets a typed module with no hand-written declarations. The loader embeds each module's class and signature
// for the drift check, so nothing reads the manifest at run time.

/** The manifest as the generator reads it: Swift type spellings, members in vtable order. */
export interface Manifest {
  modules: ModuleModel[];
  records: RecordModel[];
  enums: EnumModel[];
  /** The `@RexUnion` enums, which Bun and Node can't pass yet (`ERR_REX_NOT_ON_NODE`). */
  unions?: string[];
}

interface ModuleModel {
  className: string;
  name: string;
  members: MemberModel[];
  events: { name: string; property: string; payloadType?: string }[];
  javaScriptOnly: string[];
  /** The members, events and layouts, as the vtable reports them (the drift check). */
  signature: string;
}

interface MemberModel {
  kind: "function" | "getter";
  name: string;
  swiftName: string;
  parameters: { label?: string; name: string; type: string }[];
  returnType?: string;
  isAsync: boolean;
  isThrowing: boolean;
  abi: string;
}

interface RecordModel {
  name: string;
  fields: { name: string; type: string; hasDefault: boolean }[];
}

interface EnumModel {
  name: string;
  rawType: string;
  rawValues: string[];
}

// biome-ignore lint: the scan-exports JSON, read loosely.
type Json = any;

/** A scan-exports type tree, spelled as Swift spells it. */
function swiftType(type: Json): string {
  switch (type.kind) {
    case "primitive":
    case "ref":
      return type.name.split(".").pop();
    case "optional":
      return `${swiftType(type.wrapped)}?`;
    case "array":
      return type.set ? `Set<${swiftType(type.element)}>` : `[${swiftType(type.element)}]`;
    case "dictionary":
      return `[String: ${swiftType(type.value)}]`;
    case "buffer":
      return "RexBuffer";
    case "sharedRef":
      return `SharedRef<${type.name.split(".").pop()}>`;
    case "function":
      return `(${type.parameters.map(swiftType).join(", ")})${type.async ? " async" : ""} -> ${type.returns ? swiftType(type.returns) : "()"}`;
    default:
      throw new Error(`rex-node-types: the type kind '${type.kind}' is not a Rex type`);
  }
}

/** Reads a library's manifest (scan-exports 13, `"platform": "apple"`). */
export function readManifest(document: Json): Manifest {
  if (document.schemaVersion !== 13 || document.platform !== "apple") {
    throw new Error("rex-node-types: not an Apple Rex manifest (scan-exports 13 from rex-apple-scan)");
  }
  const exports = document.exports;
  const resultOf = (returns: Json) => (returns === undefined || (returns.kind === "primitive" && (returns.name === "Void" || returns.name === "()")) ? undefined : swiftType(returns));
  return {
    records: (exports.records ?? []).map((r: Json) => ({
      name: r.name,
      fields: r.properties.map((p: Json) => ({ name: p.name, type: swiftType(p.type), hasDefault: Boolean(p.hasDefault) })),
    })),
    enums: (exports.enums ?? []).map((e: Json) => ({
      name: e.name,
      rawType: e.rawType ? swiftType(e.rawType) : "String",
      rawValues: e.cases.map((c: Json) => String(c.rawValue ?? c.name)),
    })),
    unions: (exports.unions ?? []).map((u: Json) => u.name),
    modules: (exports.modules ?? []).map((m: Json) => {
      const members: (MemberModel & { index: number })[] = [];
      for (const f of m.functions ?? []) {
        if (!f.rex) continue;
        members.push({
          kind: "function",
          name: f.jsName ?? f.name,
          swiftName: f.name,
          parameters: f.parameters.map((p: Json) => ({ label: p.label, name: p.name, type: swiftType(p.type) })),
          returnType: resultOf(f.returns),
          isAsync: Boolean(f.async),
          isThrowing: Boolean(f.throws),
          abi: f.rex.abi,
          index: f.rex.index,
        });
      }
      for (const p of m.properties ?? []) {
        const getter = p.rex?.getter;
        if (!getter) continue;
        members.push({ kind: "getter", name: p.jsName ?? p.name, swiftName: p.name, parameters: [], returnType: swiftType(p.type), isAsync: false, isThrowing: Boolean(getter.throws), abi: getter.abi, index: getter.index });
      }
      members.sort((a, b) => a.index - b.index);
      return {
        className: m.name,
        name: m.jsName ?? m.name,
        members: members.map(({ index: _, ...member }) => member),
        events: (m.events ?? []).map((e: Json) => ({ name: e.jsName ?? e.name, property: e.name, payloadType: e.payload ? swiftType(e.payload) : undefined })),
        javaScriptOnly: m.rex?.javaScriptOnly ?? [],
        signature: m.rex?.signature ?? "",
      };
    }),
  };
}

/**
 * Where the loader finds a file: relative to the package root (from source and from a bundle), relative to the
 * generated file, or as the default export of a module (`import`: `path` is the specifier, and that module exports
 * the file's path or file URL, as a bundler's asset import does).
 */
export interface Location {
  path: string;
  base: "package" | "module" | "import";
}

export interface GenerateOptions {
  /** The manifest: the scan-exports document, or one already read with `readManifest`. */
  manifest: Manifest | Json;
  library: Location;
  /** The runtime's import specifier. Default `@improvelabs/rex`. */
  runtime?: string;
  /** For the header: what the file was generated from. */
  source?: string;
}

type Direction = "out" | "in";

class Types {
  private manifest: Manifest;

  constructor(manifest: Manifest) {
    this.manifest = manifest;
  }

  ts(type: string, direction: Direction): string {
    const text = type.trim();
    if (text.endsWith("?")) return `${this.ts(text.slice(0, -1), direction)} | null${direction === "in" ? " | undefined" : ""}`;
    const generic = (name: string) => (text.startsWith(`${name}<`) && text.endsWith(">") ? text.slice(name.length + 1, -1) : undefined);
    const optional = generic("Optional");
    if (optional !== undefined) return this.ts(`${optional}?`, direction);
    if (text.startsWith("[") && text.endsWith("]")) {
      const inner = text.slice(1, -1);
      const colon = topLevel(inner, ":");
      if (colon >= 0) return `Record<string, ${this.ts(inner.slice(colon + 1), direction)}>`;
      return `Array<${this.ts(inner, direction)}>`;
    }
    const array = generic("Array");
    if (array !== undefined) return `Array<${this.ts(array, direction)}>`;
    const set = generic("Set");
    if (set !== undefined) {
      const element = this.ts(set, direction);
      return direction === "out" ? `Set<${element}>` : `Set<${element}> | Array<${element}>`;
    }
    const dictionary = generic("Dictionary");
    if (dictionary !== undefined) return `Record<string, ${this.ts(dictionary.slice(topLevel(dictionary, ",") + 1), direction)}>`;
    switch (text) {
      case "Bool":
        return "boolean";
      case "Int8":
      case "Int16":
      case "Int32":
      case "UInt8":
      case "UInt16":
      case "UInt32":
      case "Float":
      case "Double":
        return "number";
      case "Int":
      case "UInt":
        return direction === "out" ? "number" : "number | bigint";
      case "Int64":
      case "UInt64":
        return direction === "out" ? "bigint" : "bigint | number";
      case "String":
      case "URL":
        return "string";
      case "Data":
        return "Uint8Array";
      case "Date":
        return direction === "out" ? "Date" : "Date | number | string";
    }
    if (this.manifest.records.some((r) => r.name === text)) return direction === "out" ? text : `${text}Input`;
    if (this.manifest.enums.some((e) => e.name === text)) return text;
    if (this.manifest.unions?.includes(text)) return text;
    throw new Error(`rex-node-types: '${text}' is not a Rex type`);
  }
}

function topLevel(text: string, separator: string): number {
  let depth = 0;
  for (let index = 0; index < text.length; index++) {
    const c = text[index];
    if (c === "[" || c === "<" || c === "(") depth++;
    else if (c === "]" || c === ">" || c === ")") depth--;
    else if (c === separator && depth === 0) return index;
  }
  return -1;
}

const identifier = (name: string) => (/^[A-Za-z_$][\w$]*$/.test(name) ? name : JSON.stringify(name));

function locate(location: Location, variable: string): string {
  if (location.base === "import") return "libraryFile";
  return location.base === "module"
    ? `fileURLToPath(new URL(${JSON.stringify(location.path)}, import.meta.url))`
    : `resolve(${variable}, ${JSON.stringify(location.path)})`;
}

export function generate(options: GenerateOptions): string {
  const manifest: Manifest = "schemaVersion" in options.manifest ? readManifest(options.manifest) : options.manifest;
  const types = new Types(manifest);
  const runtime = options.runtime ?? "@improvelabs/rex";
  const out: string[] = [];
  const line = (text = "") => out.push(text);

  line(`// @generated by rex-node-types${options.source ? ` from ${options.source}` : ""}. Do not edit: change the Swift`);
  line("// source, rebuild the library and its manifest, and generate again.");
  const runtimeFiles = [options.library];
  const usesPackage = runtimeFiles.some((l) => l?.base === "package");
  line(`import { loadRexLibrary, ${usesPackage ? "packageRoot, " : ""}type RexCallOptions, type RexLibrary, type RexModule } from ${JSON.stringify(runtime)};`);
  const usesModule = runtimeFiles.some((l) => l?.base === "module");
  if (usesPackage) line(`import { join as resolve } from "node:path";`);
  if (usesModule) line(`import { fileURLToPath } from "node:url";`);
  if (options.library.base === "import") line(`import libraryFile from ${JSON.stringify(options.library.path)};`);
  line();
  line("export type { RexCallOptions, RexModule };");

  for (const enumeration of manifest.enums) {
    line();
    line(`/** Swift \`enum ${enumeration.name}: ${enumeration.rawType}, RexEnum\`, by raw value. */`);
    const values = enumeration.rawType === "String" ? enumeration.rawValues.map((v) => JSON.stringify(v)) : enumeration.rawValues;
    line(`export type ${enumeration.name} = ${values.join(" | ") || "never"};`);
  }

  for (const union of manifest.unions ?? []) {
    line();
    line(`/** Swift \`@RexUnion enum ${union}\`: Bun and Node can't pass it yet (\`ERR_REX_NOT_ON_NODE\`), so no value has this type. */`);
    line(`export type ${union} = never;`);
  }

  for (const record of manifest.records) {
    for (const direction of ["out", "in"] as const) {
      line();
      const name = direction === "out" ? record.name : `${record.name}Input`;
      line(direction === "out" ? `/** Swift \`@RexRecord struct ${record.name}\`, as Swift returns it: every field. */` : `/** \`${record.name}\` as JavaScript passes it: optional fields may be left out. */`);
      line(`export interface ${name} {`);
      for (const field of record.fields) {
        const optional = direction === "in" && field.type.trim().endsWith("?");
        line(`  ${identifier(field.name)}${optional ? "?" : ""}: ${types.ts(field.type, direction)};`);
      }
      line("}");
    }
  }

  for (const module of manifest.modules) {
    line();
    const events = `${module.name}Events`;
    line(`/** The events of \`${module.name}\`, for \`addListener\`. */`);
    line(`export type ${events} = {`);
    // An event carrying a SharedRef never reaches JavaScript on Bun or Node (the Node half leaves it out).
    for (const event of module.events.filter((e) => !e.payloadType?.includes("SharedRef"))) {
      const payload = event.payloadType ? `event: ${types.ts(event.payloadType, "out")}` : "";
      line(`  ${identifier(event.name)}: (${payload}) => void;`);
    }
    line("};");
    line();
    line(`/** Swift \`@RexModule class ${module.className}\`${module.javaScriptOnly.length ? `. JavaScript only (\`@JS\`), so not here: ${module.javaScriptOnly.join(", ")}` : ""}. */`);
    line(`export interface ${module.name}Module extends RexModule<${events}> {`);
    for (const member of module.members) {
      // The Node half can't pass a closure, a RexBuffer or a SharedRef yet: those members throw ERR_REX_NOT_ON_NODE, and
      // get no type.
      const spelled = [...member.parameters.map((p) => p.type), member.returnType ?? ""];
      if (spelled.some((t) => t.includes("RexBuffer") || t.includes("SharedRef") || t.includes("->"))) {
        line(`  // \`${member.name}\` takes or returns a closure, a RexBuffer or a SharedRef, which the Node half can't pass yet.`);
        continue;
      }
      const result = member.returnType ? types.ts(member.returnType, "out") : "void";
      if (member.kind === "getter") {
        line(`  /** Swift \`var ${member.swiftName}\`${member.isThrowing ? " (throws)" : ""}. */`);
        line(`  readonly ${identifier(member.name)}: ${result};`);
        continue;
      }
      // Trailing optional parameters may be left out, except before an async member's options,
      // which rex-node reads at the position after the declared parameters.
      const required = member.isAsync ? member.parameters.length : member.parameters.reduce((last, p, i) => (p.type.trim().endsWith("?") ? last : i + 1), 0);
      const parameters = member.parameters.map((p, i) => `${identifier(p.name)}${i >= required ? "?" : ""}: ${types.ts(p.type, "in")}`);
      if (member.isAsync) parameters.push("options?: RexCallOptions");
      const effects = [member.isAsync && "async", member.isThrowing && "throws"].filter(Boolean).join(" ");
      const swift = `${member.swiftName}(${member.parameters.map((p) => `${p.label ?? "_"}:`).join("")})`;
      line(`  /** Swift \`${swift}\`${effects ? ` (${effects})` : ""}. */`);
      line(`  ${identifier(member.name)}(${parameters.join(", ")}): ${member.isAsync ? `Promise<${result}>` : result};`);
    }
    line("}");
  }

  // The loader.
  line();
  if (usesPackage) {
    line("// The package root, from source or from a bundle; the embedding host's package-bound resolver when it has one.");
    line("const host = import.meta as { resolvePackageFile?(path: string): string };");
    line(`const root = host.resolvePackageFile ? "" : packageRoot(import.meta.url);`);
    line(`const packageFile = (path: string) => (host.resolvePackageFile ? host.resolvePackageFile(path) : resolve(root, path));`);
  }
  const place = (location: Location) => (location.base === "package" ? `packageFile(${JSON.stringify(location.path)})` : locate(location, "root"));
  line("let library: RexLibrary | undefined;");
  line();
  line("/** Loads the library on first use (once per process). */");
  line("export function loadLibrary(): RexLibrary {");
  line("  library ??= loadRexLibrary(" + place(options.library) + ", {");
  line("    classes: {");
  for (const module of manifest.modules) line(`      ${JSON.stringify(module.className)}: ${JSON.stringify(module.signature)},`);
  line("    },");
  line("  });");
  line("  return library;");
  line("}");
  for (const module of manifest.modules) {
    line();
    line(`/** The \`${module.name}\` module, loading its library on first use. */`);
    line(`export function load${module.name}(): ${module.name}Module {`);
    line(`  return loadLibrary().module<${module.name}Module>(${JSON.stringify(module.name)});`);
    line("}");
  }
  return `${out.join("\n")}\n`;
}
