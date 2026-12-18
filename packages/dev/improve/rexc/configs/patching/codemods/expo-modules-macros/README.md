# @-/dev.improve.rexc.configs.patching.codemods.expo-modules-macros

Rexc's changes to [expo-modules-macros](https://github.com/expo/expo-modules-macros) (`repos/expo-modules-macros`),
applied by `vpx _patch-repos` into `repos.gen/expo-modules-macros`, which `rexc-apple` builds:

| File | Change |
| --- | --- |
| `Package.swift` | Exports the `ExpoModulesMacrosCore` library product, which `rexc-apple`'s macros build on. |
| `MacroHelpers.swift`, `JSMacro.swift` | `isModuleClass`: `@JS` accepts a `@RexcModule` class as a module. |
| `Detection.swift`, `ScanPackages.swift` | `scan-packages` reports a `@RexcModule` class as `Class._RexcExpoModule`, so autolinking lists it. |

[`__tests__/expected.patch`](__tests__/expected.patch) is the full diff. Every edit is marked with a `Rexc` comment.

To change an edit, change `codemod.ts`, then run
`REXC_UPDATE_EXPECTED=1 bun test packages/dev/improve/rexc/configs/patching/codemods/expo-modules-macros` and
`vpx _patch-repos expo-modules-macros`, and review the change to `expected.patch`. When upstream moves a file or
changes the text around an edit, `vpx _patch-repos` fails, naming the file and the anchor: update `patch.json` or the
anchor.
