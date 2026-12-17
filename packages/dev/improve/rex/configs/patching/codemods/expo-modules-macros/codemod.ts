/**
 * expo-modules-macros (`repos/expo-modules-macros`): what Rex needs from Expo's macros and scanner.
 *
 * - `Package.swift` exports the `ExpoModulesMacrosCore` library, which `rex-apple`'s macros build on: they expand
 *   a `@RexModule` class through Expo's own `@ExpoModule` implementation.
 * - `@JS` accepts a `@RexModule` class as a module (`isModuleClass` in `MacroHelpers.swift`, used by `JSMacro.swift`).
 * - `scan-packages` reports a `@RexModule` class as `Class._RexExpoModule` (`Detection.swift`, `ScanPackages.swift`),
 *   so Expo's autolinking registers the adapter that binds the instance Rex owns.
 *
 * Each edit replaces exact text inside one declaration that is selected by its syntax kind, so it touches nothing
 * else, and fails when upstream's text drifts. A file already patched is left alone. Runs in the
 * `codemod jssg run` sandbox, so it imports nothing at runtime.
 */
// jssg-types has no Swift node map, so the transform takes the untyped one.
import type { Transform, TypesMap } from "@codemod.com/jssg-types/main";

interface Replacement {
  from: string;
  to: string;
  /** How many times `from` occurs; each is replaced. Default 1. */
  count?: number;
}

interface FileEdit {
  /** The declaration the edits stay inside: a node of this kind whose text includes `includes`. */
  kind: string;
  includes: string;
  replacements: readonly Replacement[];
  /** Text added after the declaration. */
  after?: string;
}

const EDITS: Readonly<Record<string, FileEdit>> = {
  "Package.swift": {
    kind: "property_declaration",
    includes: "let package = Package(",
    replacements: [
      {
        from: `    .executable(name: "ExpoModulesMacrosTool", targets: ["ExpoModulesMacrosTool"]),\n`,
        to:
          "    // Rex: the macro implementations, for the Rex macros that delegate to them (`rex-apple/`).\n" +
          `    .library(name: "ExpoModulesMacrosCore", targets: ["ExpoModulesMacrosCore"]),\n` +
          `    .executable(name: "ExpoModulesMacrosTool", targets: ["ExpoModulesMacrosTool"]),\n`,
      },
    ],
  },
  "Detection.swift": {
    kind: "class_declaration",
    includes: "enum DetectedMacro:",
    replacements: [
      {
        from: `  case viewState = "ViewState"\n`,
        to:
          `  case viewState = "ViewState"\n` +
          "  // Rex: a `@RexModule` class, which autolinking registers through the adapter its expansion names.\n" +
          `  case rexModule = "RexModule"\n`,
      },
    ],
  },
  "ScanPackages.swift": {
    kind: "function_declaration",
    includes: "func scanPackages(",
    replacements: [
      {
        from: "let macros: Set<DetectedMacro> = [.expoModule, .sharedObject, .jsClass, .expoView]\n",
        to: "let macros: Set<DetectedMacro> = [.expoModule, .sharedObject, .jsClass, .expoView, .rexModule]  // Rex\n",
      },
      {
        from: "      case .expoView:\n        views.append(scanned)\n",
        to:
          "      case .expoView:\n        views.append(scanned)\n" +
          "      case .rexModule:\n" +
          "        // Rex: Expo registers the adapter (`RexExpoModule<Class>`), which binds the instance that Rex owns,\n" +
          "        // so the generated provider lists `Class._RexExpoModule.self`, not the class.\n" +
          "        modules.append(\n" +
          "          ScannedClass(\n" +
          '            name: "\\(detection.name)._RexExpoModule",\n' +
          "            jsName: scanned.jsName,\n" +
          "            accessLevel: scanned.accessLevel,\n" +
          "            platforms: scanned.platforms,\n" +
          "            file: scanned.file\n" +
          "          )\n" +
          "        )\n",
      },
    ],
  },
  "JSMacro.swift": {
    kind: "function_declaration",
    includes: "private func diagnosePlacement(",
    replacements: [
      {
        from: `    classDecl.attributes.firstAttribute(named: "ExpoModule") != nil\n`,
        to: "    isModuleClass(classDecl)  // Rex\n",
        count: 2,
      },
    ],
  },
  "MacroHelpers.swift": {
    kind: "function_declaration",
    includes: "internal func isBindingClass(",
    replacements: [
      {
        from: `  return classDecl.attributes.firstAttribute(named: "ExpoModule") != nil\n`,
        to: "  return isModuleClass(classDecl)  // Rex\n",
      },
    ],
    after:
      "\n\n" +
      "/// Rex: true when the class is a module: `@ExpoModule`, or Rex's `@RexModule`, which expands `@ExpoModule` and\n" +
      "/// binds the plain `@JS` members of its class the same way.\n" +
      "internal func isModuleClass(_ classDecl: ClassDeclSyntax) -> Bool {\n" +
      `  return classDecl.attributes.firstAttribute(named: "ExpoModule") != nil\n` +
      `    || classDecl.attributes.firstAttribute(named: "RexModule") != nil\n` +
      "}",
  },
};

function occurrences(text: string, needle: string): number {
  let count = 0;
  for (let at = text.indexOf(needle); at !== -1; at = text.indexOf(needle, at + needle.length))
    count++;
  return count;
}

const codemod: Transform<TypesMap> = async (root) => {
  const file = root.filename();
  const name = file.slice(file.lastIndexOf("/") + 1);
  const edit = EDITS[name];
  if (edit === undefined) throw new Error(`${file}: expo-modules-macros has no edit for ${name}`);
  const rootNode = root.root();

  // oxlint-disable-next-line typescript/no-unsafe-type-assertion -- the node kind is checked at runtime
  const candidates = rootNode.findAll({ rule: { kind: edit.kind as never } });
  const matches = candidates.filter((node) => node.text().includes(edit.includes));
  if (matches.length !== 1) {
    throw new Error(
      `${file}: expected one ${edit.kind} with ${JSON.stringify(edit.includes)}, found ${matches.length}`,
    );
  }
  const node = matches[0]!;
  let text = node.text();
  if (edit.replacements.every(({ to }) => text.includes(to))) return null;

  for (const { from, to, count = 1 } of edit.replacements) {
    const found = occurrences(text, from);
    if (found !== count) {
      throw new Error(
        `${file}: expected ${count} of ${JSON.stringify(from.slice(0, 100))} in ${edit.includes}, found ${found}. ` +
          "Upstream drifted: update the codemod.",
      );
    }
    text = text.replaceAll(from, to);
  }
  return rootNode.commitEdits([node.replace(text + (edit.after ?? ""))]);
};

export default codemod;
