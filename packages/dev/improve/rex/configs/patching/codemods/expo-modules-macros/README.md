# @-/dev.improve.rex.configs.patching.codemods.expo-modules-macros

Rex's changes to [expo-modules-macros](https://github.com/expo/expo-modules-macros) (`repos/expo-modules-macros`),
applied by `vpx _patch-repos` into `repos.gen/expo-modules-macros`, which `rex-apple` builds:

| File | Change |
| --- | --- |
| `Package.swift` | Exports the `ExpoModulesMacrosCore` library product, which `rex-apple`'s macros build on. |
| `MacroHelpers.swift`, `JSMacro.swift` | `isModuleClass`: `@JS` accepts a `@RexModule` class as a module. |
| `Detection.swift`, `ScanPackages.swift` | `scan-packages` reports a `@RexModule` class as `Class._RexExpoModule`, so autolinking lists it. |

[`__tests__/expected.patch`](__tests__/expected.patch) is the full diff. Every edit is marked with a `Rex` comment.

To change an edit, change `codemod.ts`, then run
`REX_UPDATE_EXPECTED=1 bun test packages/dev/improve/rex/configs/patching/codemods/expo-modules-macros` and
`vpx _patch-repos expo-modules-macros`, and review the change to `expected.patch`. When upstream moves a file or
changes the text around an edit, `vpx _patch-repos` fails, naming the file and the anchor: update `patch.json` or the
anchor.
