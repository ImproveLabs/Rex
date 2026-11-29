# AGENTS.md

`expo-modules-macros` is the Swift compiler plugin that implements the macros declared by `expo-modules-core`, plus a source scanner CLI built into the same executable. Read `README.md` first for what each macro does and how the plugin reaches the compiler.

## Layout

- `Package.swift`: the SwiftPM package, at the root so that its identity is `expo-modules-macros` (an `apple/` manifest would have the identity `apple`, which conflicts with other packages that keep theirs in `apple/`). The targets name their paths under `apple/`. The `ExpoModulesMacrosPlugin` library product vends the macro target to Swift packages through a target of the same name, and its name must differ from the macro target's. The test targets are declared only when `apple/Tests` exists, because the published npm package leaves it out.
- `apple/Sources/ExpoModulesMacrosCore`: the macro implementations, in a library target so that both executables below can link them. `Macros/` holds one file per macro, and `Support/` the code that several macros share. `ProvidedMacros.swift` lists every macro with its attribute name and conformances in `ProvidedMacro.all`. `PluginServer.swift` runs the compiler plugin protocol with a provider that resolves the macros of `ProvidedMacro.all` by type name, because the default `CompilerPlugin` lookup expects them in a module named `ExpoModulesMacros`. It uses the `@_spi(PluginMessage)` API of swift-syntax.
- `apple/Sources/ExpoModulesMacros`: the `.macro` target that the `ExpoModulesMacrosPlugin` product vends to Swift packages. It only runs the plugin server, so Swift packages don't compile the CLI.
- `apple/Sources/ExpoModulesMacrosPlugin`: an empty target that the `ExpoModulesMacrosPlugin` product holds in place of the macro target, which it depends on. Xcode fails an iOS build when the product holds the macro target directly (see `Package.swift`).
- `apple/Sources/ExpoModulesMacrosTool`: the executable that ships as `apple/ExpoModulesMacros` and in the Windows and Linux packages. `main.swift` runs the plugin server without arguments and sends any invocation with arguments to the CLI.
- `apple/Sources/ExpoModulesCLI`: the library behind the command-line tool. `CLI.swift` parses the arguments, `Commands/` holds one directory per subcommand (`ScanPackages/` for autolinking, `ScanExports/` for type generation, `Expand/` for `expand`, with `MacroExpander.swift`, which runs the macros in process, and `Fix/` for `fix`, which applies the Fix-Its that `expand` reports), and `Core/` holds the shared parsing, `#if` evaluation and output.
- `apple/Sources/ExpoModulesOptimized`: declarations for the `@OptimizedFunction` macro.
- `apple/Tests`: `ExpoModulesMacrosTests` (expansion tests and `MacroScannerParityTests.swift`, which cross-checks macro diagnostics against `scan-exports` and `scan-packages`) and `ExpoModulesCLITests`.
- `platforms/`: the Windows packages `@expo/modules-macros-win32-x64` and `-arm64`, and the Linux packages `@expo/modules-macros-linux-x64` and `-arm64` (a `package.json` with `os` and `cpu`, plus `libc` on Linux, a README and a copy of `LICENSE`). The Publish workflow runs `scripts/set-platform-versions.js` to give them the version of this package. Their `ExpoModulesMacros.exe` (Windows) or `ExpoModulesMacros` (Linux) is written there by `pnpm run build` on that platform and isn't committed.
- `apple/PodTests`: a stub test so that `expo/expo` native tests can install this package as a pod. Do not add real tests here.
- `src/`: the TypeScript wrapper around the scanner CLI (`index.ts`), platform binary resolution (`binary.ts`), the `expo-modules-macros` bin entry (`cli.ts`), and `types.ts`, which mirrors the Swift `Codable` output types by hand.
- `tests/`: Node unit tests (`wrapper.test.js`, `portability.test.js`) run with `pnpm test`.
- `scripts/build.js` (`pnpm run build`): builds the release binaries: the universal macOS `apple/ExpoModulesMacros` (committed and published; accepts `--require-universal` to fail instead of falling back to one slice when Rosetta is unavailable), and on Windows and Linux `platforms/win32-<arch>/ExpoModulesMacros.exe` or `platforms/linux-<arch>/ExpoModulesMacros` for the host architecture (not committed; published in that package).
- `scripts/swift-format.js` (`pnpm run swift:format`, `pnpm run swift:lint`): runs swift-format on the `.swift` files that Git tracks or doesn't ignore, with the configuration in `.swift-format`, and warns when the local version differs from `SWIFT_FORMAT_VERSION` in `.github/workflows/swift-format.yml`.
- `scripts/check-portability.js` (`pnpm run check:portability`): checks `apple/Sources/` for unguarded `import Foundation` and `Foundation`-only APIs (`FileHandle`, `NSRegularExpression`, `CharacterSet`, `NSString`, `.enumerator(`) that break Linux and Windows `FoundationEssentials` builds.
- `scripts/check.js` (`pnpm run check`): runs the local verification sequence (portability lint, `swift:lint`, `swift build`, `swift test`, `check-compile.js` on macOS unless `--skip-compile` is passed, `typecheck`, `build:ts`, `node --test "tests/**/*.test.js"`, and `check-scan.js . --binary <debug-bin>`).
- `scripts/check-compile.js` (macOS only): compiles the `@ViewProps`, `@ExpoView`, `@SharedObject`, `@JSClass`, `@Record`, `@Union`, `@ExpoModule`, `@Event` and `@JS` expansions of the fixtures in `scripts/check-compile` with `swiftc` and a given plugin binary, and runs them, without a default isolation, with library evolution (also building a client from the `.swiftinterface`), and with `-default-isolation MainActor`. Warnings fail it. `Core.swift` holds stand-ins for the core and JSI symbols that the expansions use, `Props.swift` the props structs, `Views.swift` the UIKit and SwiftUI views, `SharedObjects.swift` the shared object classes, `JSClasses.swift` the `@JSClass` classes, `JSClassErrors.swift` the `@JSClass` classes that must fail to type-check (each after an `// expect-error` line), `Records.swift` the `@Record` types, `Unions.swift` the `@Union` enums, `Modules.swift` the `@ExpoModule`, `@Event` and `@JS` fixtures, and `main.swift` checks the decoded and reset values, the views, the JavaScript class chains, records, unions, modules and events at run time.

## Commands

Swift 6.2 is required (Xcode 26 or newer on macOS). The package manager is pnpm, at the version in `packageManager` in `package.json`.

```sh
pnpm run check               # full local validation (pass --skip-compile to skip check-compile.js)
swift build                  # debug build
swift test                   # all Swift tests
pnpm install                 # TypeScript dependencies
pnpm run typecheck           # TypeScript wrapper
pnpm test                    # compile TypeScript and run Node unit tests
pnpm run build               # release binary (slow; on macOS uses Rosetta for x86_64)
pnpm run swift:format        # format the Swift sources in place
pnpm run swift:lint          # check the formatting, as CI does
pnpm run check:portability   # check FoundationEssentials guards in apple/Sources/
node scripts/check-compile.js .build/debug/ExpoModulesMacrosTool  # compile and run expansions (macOS, after swift build)
node scripts/check-scan.js . --binary .build/debug/ExpoModulesMacrosTool  # end-to-end wrapper scan against the debug tool
```

CI runs on macOS (`.github/workflows/macos.yml`), on Windows x64 and arm64 (`.github/workflows/windows.yml`), and on Linux x64 and arm64 (`.github/workflows/linux.yml`). On macOS it checks `FoundationEssentials` portability, runs `swift test`, starts `scripts/check-compile.js` with the debug tool as a background step, which compiles and runs the expansions of the fixtures, then runs the release build with `--require-universal`, checks both binary slices, runs `pnpm run typecheck` and `pnpm test`, scans through the TypeScript wrapper with `scripts/check-scan.js`, and waits for the compile check. On Windows it builds and tests the package, builds the release binary, checks that it starts without the Swift runtime, packs it into its `platforms/` package (checking the files and the `os`/`cpu` fields), installs that package, runs `pnpm test`, and scans through the TypeScript wrapper with `scripts/check-scan.js`, which must find the executable there. On Linux it does the same in the `swift:6.4.0-rhel-ubi9` image, and also checks that no Swift library is linked dynamically, the newest glibc symbol version that the binary needs, and that the package keeps the executable bit. On every platform, `check-scan.js` also requires `scanExports` to report the surface in `scripts/check-scan-exports.json` for its fixture, so the generated types are the same on each OS. The Swift Format workflow (`.github/workflows/swift-format.yml`) builds the pinned swift-format version and runs `pnpm run swift:lint`. Code in `Sources` and `Tests` must not assume Apple platforms or POSIX paths.

## Windows

- Outside Apple platforms, `Sources` import `FoundationEssentials` instead of `Foundation` (`#if canImport(FoundationEssentials)`). Full Foundation brings in ICU, which would add tens of megabytes to the statically linked Windows binary. Don't use APIs that only `Foundation` has (`FileHandle`, `NSRegularExpression`, `CharacterSet`, `FileManager.enumerator`, `NSString` path methods); `Core/StandardStreams.swift` writes to stdout and stderr.
- The Windows binaries link the Swift runtime statically (`-static-stdlib`), because Swift has no stable ABI on Windows and the scanner must also run without a Swift toolchain. SwiftPM's `--static-swift-stdlib` has no effect there.

## Linux

- The `FoundationEssentials` rule above applies on Linux too.
- The Linux binaries link the Swift runtime statically (`-static-stdlib`; SwiftPM's `--static-swift-stdlib` doesn't apply to the macro tool here either) but link glibc and the GNU C++ runtime dynamically, so they need the glibc version they were built against or a newer one. CI and the Publish workflow build them in `swift:6.4.0-rhel-ubi9` (glibc 2.34), and the Linux workflow fails when the binary needs a newer glibc symbol than `MAX_GLIBC_VERSION`. A change to the build image must keep these and the glibc version in the READMEs in sync.

## Conventions

- swift-format formats the Swift sources. After you change Swift code, run `pnpm run swift:format` and then `pnpm run swift:lint`, which also reports the rules that the formatter doesn't fix. `.swift-format` is a copy of the configuration in `expo/expo`, so keep the two the same. Each repository pins its own swift-format version.
- The scripts run the swift-format on `PATH`, or on macOS the one in Xcode when there is none. CI builds the version in `SWIFT_FORMAT_VERSION` (`.github/workflows/swift-format.yml`, also named in the README), which can format differently from the one in Xcode. When CI reports a finding that the local lint doesn't, fix it as CI reports it.
- Write new doc comments as `///` line comments, not `/** */` blocks.
- Tests use Swift Testing (`import Testing`, `@Test`) with backtick-quoted descriptive names, for example ``func `Prunes .build, Pods, .git, and node_modules directories`()``.
- Macro tests compare full expansions with `assertMacroExpansion` from `SwiftSyntaxMacrosGenericTestSupport`, using `indentationWidth: .spaces(2)`. Each test file wraps it in a local `assertExpansion` helper that passes `recordIssue` (`IssueRecording.swift`) as the failure handler. `assertMacroExpansion` counts diagnostic `line` numbers from line 1 of `originalSource`, so any leading blank line or `import` shifts every expected `line` in `DiagnosticSpec`.
- CLI tests reach internal API with `@testable import ExpoModulesCLI`. Do not make its types `public` only for tests.
- `@JS` applies to functions, properties and initializers. Do not write code or comments that assume it marks only functions.
- Code comments describe the code as it is. Do not refer to open PRs, branches or planned work.

## Changing macros

- The scanner re-implements the macros' naming and member rules on the syntax tree; it does not call the macro code. When a macro changes which members it binds or how it names them (the `@JS` name override, the `on` prefix `@Event` strips, which properties `@Record` treats as fields), change `scan-exports` to match, or generated TypeScript types drift from the runtime. `MacroScannerParityTests.swift` checks that `expand` and the scanners stay in sync on shared cases.
- The expansion tests compare text, so they don't show whether the generated code compiles. After a change to the code that `@ViewProps` or `@ExpoView` generates, or to the class hooks and conformances that `@SharedObject` or `@JSClass` generates, run `swift build` and `node scripts/check-compile.js .build/debug/ExpoModulesMacrosTool`. A new case that the generated code must handle gets a props struct in `scripts/check-compile/Props.swift`, a view in `Views.swift`, a shared object class in `SharedObjects.swift` or a `@JSClass` class in `JSClasses.swift`, and a check in `main.swift` when its values matter.
- The compiler passes a macro only the conformances that a type doesn't have yet, and `@JSClass` tells a root from a subclass, and a shared object from a class that can have the macro, by them. `expand` passes every conformance, so it sets `ExpandHints` (`ExpoModulesMacrosCore/Support/ExpandHints.swift`) from all the files that it expands, and `@JSClass` reads it. Keep `expandHints(in:)` (`Commands/Expand/MacroExpander.swift`) in step with the macros that give a class a JavaScript class. `scripts/check-compile/JSClassErrors.swift` checks with the compiler that `@JSClass` reports a class below a shared object.
- When the `scan-exports` output changes on purpose, update `scripts/check-scan-exports.json`: run `swift build`, then `node scripts/check-scan.js . --update .build/debug/ExpoModulesMacrosTool`, and review the diff. CI compares it with the output on macOS, Windows and Linux.
- The scanner only parses files that pass the pre-filter, `MacroPrefilter` in `ExpoModulesCLI/Core/SourceScan.swift`. The one exception: `scan-exports` also parses a skipped file that declares a class through which a `@SharedObject` or `@JSClass` class inherits (`plainClassesDeclaringSuperclasses` in `Commands/ScanExports/PlainClasses.swift`). Each command builds it from the `macros` and `conformances` arguments of its `scanFiles` call. A new attribute or conformance the scanner must detect has to be added to those arguments (an attribute also needs a `DetectedMacro` case), or files that use it are skipped without an error.
- A new macro needs: the implementation in `apple/Sources/ExpoModulesMacrosCore/Macros`, an entry in `ProvidedMacro.all` in `ProvidedMacros.swift` (with the attribute name and the conformances of its declaration), an expansion test file, the `#externalMacro` declaration in `expo-modules-core`, and an entry in the macro list in `README.md`.

### Impact map

| When you change... | Also check or update... | Verify with... |
| --- | --- | --- |
| Macro codegen (`ExpoModulesMacrosCore/Macros/`) | `scripts/check-compile/` fixtures and `main.swift` | `swift test` and `node scripts/check-compile.js .build/debug/ExpoModulesMacrosTool` |
| Macro naming, member binding, or validation rules | `Commands/ScanExports/` (`SurfaceVisitor.swift`, `ResolveRefs.swift`), `Commands/ScanPackages/`, `MacroScannerParityTests.swift`, `scripts/check-scan-exports.json` | `swift test` and `node scripts/check-scan.js . --binary .build/debug/ExpoModulesMacrosTool` |
| Macro attribute names, signatures, or conformances | `ProvidedMacros.swift`, `Commands/Expand/MacroExpander.swift` (`expandHints`), `Core/SourceScan.swift` (`DetectedMacro`), `scripts/check-compile/Core.swift`, `expo-modules-core` (`ExpoModulesMacros.swift`), `README.md` | `pnpm run check` |
| Scanner or CLI JSON output shapes (`ScanPackages`, `ScanExports`, `Expand`, `Fix`) | Matching `schemaVersion` constant (if breaking), `src/types.ts`, `src/index.ts`, `tests/wrapper.test.js`, `scripts/check-scan-exports.json` | `pnpm run check` |
| Any file under `apple/Sources/` | `FoundationEssentials` guards and formatting | `pnpm run check:portability`, `pnpm run swift:format`, `pnpm run swift:lint` |

## Contracts with other packages

- **Macro declarations live in `expo-modules-core`** (`ios/Core/ExpoModulesMacros.swift` in `expo/expo`), as `#externalMacro(module: "ExpoModulesMacros", type: ...)`. Adding a macro, renaming a macro type or changing a macro's signature needs a matching edit there, and the type must be listed in `ProvidedMacro.all` in `ProvidedMacros.swift`, with the same attribute name and conformances as the declaration: those of the extension role, and those that only the member role lists, since `expand` passes one list to both roles. `scripts/check-compile/Core.swift` copies the `@ViewProps`, `@ExpoView`, `@SharedObject` and `@JSClass` declarations, `AnyViewProps` (`ios/Core/Views/v2/AnyViewProps.swift`), the requirements of the view protocols (`AnyNativeView.swift` and `AnyNativeSwiftUIView.swift` in the same directory), the requirements of `AnyJavaScriptClass`, and the hooks of `SharedObject` (`ios/Core/SharedObjects/SharedObject.swift`), so a change to them in core needs the same change there.
- **Generated code calls `expo-modules-core` API.** An expansion that uses a new core symbol only works with a core version that has it.
- **Scanner output is versioned.** `scanPackagesSchemaVersion` (`Commands/ScanPackages/ScanPackages.swift`), `scanExportsSchemaVersion` (`Commands/ScanExports/ExportedSurface.swift`), `expandSchemaVersion` (`Commands/Expand/ExpandReport.swift`), and `fixSchemaVersion` (`Commands/Fix/RunFix.swift`) change independently. When the output shape of a command changes in a way that breaks a consumer, bump its version and update the matching `SUPPORTED_*_SCHEMA_VERSION` constant. A new field that older consumers can ignore doesn't need a bump, but still update the mirror types in `src/types.ts`. The TypeScript wrapper throws when a report's version differs from its constant. `expo-modules-autolinking` gets the `scan-packages` report through the wrapper, and when the call throws, it links only the modules declared in `expo-module.config.json`.
- **The binary path is part of the contract.** `expo-modules-autolinking` resolves this package from `expo-modules-core` and passes `-load-plugin-executable <package>/apple/<binary>#ExpoModulesMacros` to the compiler. The scanner wrapper in autolinking uses the same path, and `expo-modules-cli` uses `getScannerBinaryPath()`. On Windows the binary is `ExpoModulesMacros.exe` in `@expo/modules-macros-win32-<arch>`, and on Linux `ExpoModulesMacros` in `@expo/modules-macros-linux-<arch>`. Renaming or moving a binary needs a matching change in `expo/expo`.
- **Swift packages depend on the product.** A Swift package that declares or uses the macros depends on the `ExpoModulesMacrosPlugin` product and builds the plugin from source, without the binary. Renaming the product or the macro target, or moving `Package.swift`, needs a matching change in `expo/expo`.

## Releases

- Do not rebuild or commit the binary under `apple/` in a feature change. Only the **Publish** workflow (`.github/workflows/publish.yml`, manual) rebuilds it, and it commits the result as `Release vX.Y.Z` after the npm publish succeeds. It also builds the Windows and Linux binaries and publishes them in the `platforms/` packages, with the same version. Before it publishes anything, it installs each binary from its packed package and scans through the TypeScript wrapper with `scripts/check-scan.js`.
- Do not edit the `version` in `package.json` by hand. The Publish workflow bumps it.
- The workflows install dependencies and run scripts with pnpm, but they pack, version and publish with npm (`npm pack`, `npm version`, `npm publish`), because the packages use npm trusted publishing (OIDC). Keep those commands on npm.
- Commit and PR titles are short and imperative, with code identifiers in backticks, for example ``Report `@Union` types in `scan-exports` ``.

## Installed copies

In `node_modules`, a CocoaPods build runs the prebuilt binary `apple/ExpoModulesMacros` (on Windows and Linux, the binary from `@expo/modules-macros-<platform>-<arch>`); editing the Swift sources there has no effect. Macro and scanner fixes belong in this repository and ship in a new release. The TypeScript wrapper ships compiled in `build/`, since `src/` is not published.
