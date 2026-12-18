# @-/dev.improve.rexc.configs.patching.codemods.expo-modules-v2-android

Rexc's changes to Expo's [expo-modules-v2-android](https://github.com/expo/expo-modules-v2-android)
(`repos/expo-modules-v2-android`), applied by `vpx _patch-repos` into `repos.gen/expo-modules-v2-android`, the root
project of Rexc's Gradle build (`settings.gradle.kts`). Rexc's own files are not here but in
[`packages/dev/improve/rexc/android`](../../../android): these edits only change upstream's files, and its build
scripts add Rexc's directories to the modules that need them.

| Area | Edits |
| --- | --- |
| [`build-edits.ts`](build-edits.ts) | Rexc's Maven group and repository (`build.gradle.kts`); Rexc's version and test libraries (`gradle/libs.versions.toml`); `:test-support` links rexc-jsi. |
| [`api-edits.ts`](api-edits.ts) | `:api`: Rexc's Kotlin and C++ and Kolibri's replaced `env.cpp` in its build; librexc-core and rexc-jsi in its CMake build; the module registry, promises, events, buffers and converters Rexc hooks into. |
| [`compiler-plugin-edits.ts`](compiler-plugin-edits.ts) | `:compiler-plugin`: Rexc's sources, test fixtures and test data in its build (and a test suite for Rexc's tests); Spec members, `@RS` functions, unions and buffers through the checkers and IR. |
| [`gradle-plugin-edits.ts`](gradle-plugin-edits.ts) | `:gradle-plugin`: Rexc's sources in its build; the `typegen { }` option. |
| [`react-edits.ts`](react-edits.ts) | `:react`: Rexc's Kotlin, C++ and consumer rules in its build, librexc-core in the AAR and its `cpp` zip; the React runtime and context. |

[`__tests__/expected.patch`](__tests__/expected.patch) is the full diff. Every edit is marked with a `Rexc` comment,
and [UPSTREAM.md](../../../../../../../UPSTREAM.md) explains them.

Each edit replaces exact text inside one declaration, the node of its syntax kind that starts with `startsWith`
([`anchored-edits`](../../anchored-edits)); edits to imports, includes and `CMakeLists.txt` replace text in the whole
file. They were first derived from the hunks of Rexc's fork, and are kept by hand since.

To change an edit, change its `*-edits.ts`, then run
`REXC_UPDATE_EXPECTED=1 bun test packages/dev/improve/rexc/configs/patching/codemods/expo-modules-v2-android` and
`vpx _patch-repos expo-modules-v2-android`, and review the change to `expected.patch`. When upstream moves a file or
changes the text around an edit, `vpx _patch-repos` fails, naming the file and the anchor: update `patch.json` or the
anchor.
