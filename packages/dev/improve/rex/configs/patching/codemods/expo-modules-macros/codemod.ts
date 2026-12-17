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
 * else, and fails when upstream's text drifts (`@-/dev.improve.rex.configs.patching.anchored-edits`).
 */
import {
  anchoredEdits,
  type AnchoredEdits,
} from "@-/dev.improve.rex.configs.patching.anchored-edits";

const EDITS: AnchoredEdits = {
  "Package.swift": [
    {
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
  ],
  "apple/Sources/ExpoModulesCLI/Core/Detection.swift": [
    {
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
  ],
  "apple/Sources/ExpoModulesCLI/Commands/ScanPackages/ScanPackages.swift": [
    {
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
  ],
  "apple/Sources/ExpoModulesMacrosCore/Macros/JSMacro.swift": [
    {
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
  ],
  "apple/Sources/ExpoModulesMacrosCore/Support/MacroHelpers.swift": [
    {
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
  ],
};

export default anchoredEdits("expo-modules-macros", EDITS);
