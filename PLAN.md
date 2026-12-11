# Plan

1. **Builds as imported.** `apple/`: `swift build` and its tests. `android/`: Gradle `build` and its tests. Record the
   toolchains (Swift, Xcode, Kotlin 2.2.21, JDK) and any fix needed.
2. **Rename the API.** `@ExpoModule`→`@RexModule`, `@JS`→`@Rust`, packages and module names (`ExpoModulesMacros` →
   `RexMacros`, `io.github.expo.modules.v2` → `dev.improve.rex`), with Expo's tests passing under the new names.
   Keep upstream merges workable: renames in one commit each.
3. **Apple path end to end.**
   - `RexCore` (the Swift runtime without JSI).
   - The decorate step targeting the C entry table.
   - The `rex` crate's Apple loader.
   - A macOS test where Rust calls `add`, an `async throws` function, a property, and an `@Event` with start/stop hooks.
4. **Android path end to end.**
   - The Kolibri C API replacing `jsi/` and `react/`.
   - The `rex-android-sys` crate.
   - The same test on a desktop JVM (Expo's `test-app` and `benchmark` run there), then on the Android emulator.
   - A hot-call benchmark against Expo's numbers.
5. **Codegen.**
   - The Kotlin manifest, emitted by the compiler plugin next to its trampolines.
   - `rex-codegen`: merge, cfg, mismatch errors, mocks.
   - `rex-cli` `scaffold`, `generate --check`, `check`.
6. **VRCode proof.**
   - Android only: the tutorial host.
   - Apple only: `MacPower`.
   - Both platforms: the clipboard.
   - Measured on the headset.
7. **VRCode sweep.** Every platform trait becomes a Rex module. `#[vrcode_platform::platform]`, the UniFFI platform
   bindings and android-shims are deleted.
