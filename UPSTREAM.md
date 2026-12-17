# Upstream

## Pins

| Component | Version | In this repository |
| --- | --- | --- |
| [expo/expo-modules-macros](https://github.com/expo/expo-modules-macros) | v0.49.0 (a9b296deb6) | submodule `repos/expo-modules-macros`, patched into `repos.gen/expo-modules-macros` (below) |
| [expo/expo-modules-v2-android](https://github.com/expo/expo-modules-v2-android) | v0.3.2 (b6f8b78) | `android/`, imported with history (remote `expo-v2-android`); also submodule `repos/expo-modules-v2-android`, which `android/` moves to next (below) |
| [expo/kolibri](https://github.com/expo/kolibri) | 0.3.2 | not imported: `android/` consumes the published runtime and its `cpp` zip |
| Expo SDK | 59 | expo-modules-core 59.0.3 depends on exactly expo-modules-macros 0.49.0 and uses expo-modules-v2-android 0.3.2 |
| expo-modules-core | 59.0.3 | patched in the consuming app (below) |
| React Native | 0.89.0 | the Expo 59 example apps |
| Kotlin | 2.3.21 | `-PkotlinVersion=2.3.21`; the catalog default stays upstream's 2.2.10 |
| Android NDK | 28.2.13676358 | what expo-modules-core 59 compiles `librex-core` with in an app; the fork's own `:react` and `:rex-device` builds pin 27.1.12297006 |
| Android Gradle Plugin, JDK | 9.2.1, 17 | as upstream |
| Swift | 6.4, Swift 6 language mode | swift-syntax 604 |

Minimum platforms: **iOS 18 and macOS 15** (`rex-apple/Package.swift`; RexCore and the fixtures use the
Synchronization module), and Android minSdk 24 (the `expo-modules-v2-react` AAR).

A Rex module is also an Expo module, so each half must match the Expo SDK the consuming app runs. Move a pin only
together with that Expo SDK.

## Submodules and codemods

Each upstream is a Git submodule in `repos/<name>`, pinned at the commit in the table, and left unedited. Rex's changes
to it are [jssg](https://docs.codemod.com/jssg) codemods in
[`packages/dev/improve/rex/configs/patching/codemods`](packages/dev/improve/rex/configs/patching/codemods), one
package per set of changes, each naming its repository and the files it edits. `vpx _patch-repos`
([generator](packages/dev/improve/rex/configs/patching/generator/README.md)) copies the pinned commit of each
submodule to `repos.gen/<name>` (not committed) and runs the codemods there; the builds use that copy. After a clone:

```sh
git submodule update --init
vp install          # runs `vpx _patch-repos`
```

A codemod selects the declaration it edits by its syntax kind and replaces exact text inside it, so `_patch-repos`
fails, naming the file and the text, when upstream moves the file or changes that text. Each codemod package's
`__tests__/expected.patch` is the full diff it makes to the pinned commit, and its test checks it.

Keep Rex's own code in Rex's own directories, and edit an upstream file only where Rex has no other way in: every edit
is a codemod to maintain. Mark each edit with a `Rex` comment.

## How the Android import was made

`android/` was imported with a subtree merge (`git read-tree --prefix=…`), so its history is part of this repository.
It moves to `repos/expo-modules-v2-android` and codemods next, as `apple/` did; until then it is taken from upstream as
below.

`android/` was first imported at upstream `main` (0e1fc5be3e, three breaking commits after v0.3.2) and then set back to
the v0.3.2 tree by the commit "Pin android/ to expo-modules-v2-android v0.3.2" (c49ae3b). Git therefore considers
upstream history up to 0e1fc5be3e merged already.

## Taking upstream changes

expo-modules-macros, to a newer release tag:

```sh
git -C repos/expo-modules-macros fetch --tags
git -C repos/expo-modules-macros checkout <tag>
vpx _patch-repos expo-modules-macros        # fails if a codemod's anchors drifted: update the codemod
REX_UPDATE_EXPECTED=1 bun test packages/dev/improve/rex/configs/patching/codemods/expo-modules-macros
(cd rex-apple && swift build && swift test)
git add repos/expo-modules-macros packages/dev/improve/rex/configs/patching/codemods/expo-modules-macros
```

Review the change to `expected.patch`, and update this table.

Android, to a newer release tag (`git remote add expo-v2-android https://github.com/expo/expo-modules-v2-android.git`
once, then `git fetch expo-v2-android --tags`):

1. If the tag is at or before 0e1fc5be3e, set the tree directly, as the pin commit did:
   `git rm -r -q android && git read-tree --prefix=android/ -u '<tag>^{tree}'`, then re-apply Rex's own changes under
   `android/` from the previous commit.
2. If the tag is after 0e1fc5be3e, first restore what the pin removed (`git revert c49ae3b`, resolving against Rex's
   own changes), then `git merge -X subtree=android/ <tag>`.

After a merge, update the Kolibri version in `android/gradle/libs.versions.toml` to the one the tag uses, check that
the replacement `env.cpp` (below) still matches Kolibri's `env.h`, and rebase the expo-modules-core patches on the
matching Expo SDK.

Keep Rex's own code in new files and directories, and do not rename Expo's packages or identifiers: both upstreams
change often, and edits in place conflict on every merge. Mark each edit to an upstream file with a `Rex` comment.

## Rex's changes inside the upstream trees

### expo-modules-macros

5 files, in the codemod package
[`expo-modules-macros`](packages/dev/improve/rex/configs/patching/codemods/expo-modules-macros/README.md):

| File | Change |
| --- | --- |
| `Package.swift` | Exports the `ExpoModulesMacrosCore` library product, which `rex-apple` builds on. |
| `MacroHelpers.swift`, `JSMacro.swift` | `isModuleClass`: `@JS` accepts a `@RexModule` class as a module. |
| `Detection.swift`, `ScanPackages.swift` | `scan-packages` reports a `@RexModule` class as `Class._RexExpoModule`, so autolinking lists it. |

### `android/`

70 upstream files modified since the pin (+1331/−117 lines); everything else Rex adds is in new files. No JSI
file is touched.

| Area | Change |
| --- | --- |
| `api` | `ExpoContext.sharesModules` and `ModuleRegistry` (a module owned by Rex's context stays bound there); `Module.rex$ExpoModulesV2()` (the stamped member table); `AsyncContext`, `PromiseHandle` (Rust awaits `suspend` and `Promise` results); `FunctionConverter` (a `ForeignFunction` supplies the lambda); `Event` (Rust subscribers count as observers); `ExpectedType.cpp` (a function slot is an `Object`); `SharedRefConverter` (a platform object crosses the binary buffer as a JNI global-reference handle, lent or given, instead of failing); `CMakeLists.txt`, `build.gradle.kts` (`librex-core`, the Kolibri patch). |
| `compiler-plugin` | 14 source files: `@RexModule` and a `@RexSpec`'s members treated as `@ExpoModule` and `@JS`, Rex's checks, the member table Rust binds against. Also the `moduleFunctions` box test and the two compat `GenerateTests.kt`. |
| `gradle-plugin` | No Rex option: the `rexManifest` option went with the class-first path (REX.md section 13, S5). The typegen extension and task are carried from upstream's typegen work. |
| `react` | `ExpoModulesV2React` loads the JSI bridge itself (Kolibri lives in `librex-core`); `ReactRuntime.attach` takes any `ExpoContext`; `ReactExpoContext` implements `AndroidExpoContext`; `ReactContextExtensions`; `consumer-rules.pro` (keeps `dev.improve.rex.**`, `@RexModule` members and `SharedRef.getRef` for R8); `CMakeLists.txt` (`librex-core`). |
| Root | `build.gradle.kts` (group `dev.improve.rex`, the `rexMavenRepo` repository), `settings.gradle.kts` (Rex's projects), `gradle/libs.versions.toml` (`0.3.2-rex.1`). |
| `README.md` | The typegen section, carried from upstream's typegen work. |

**Kolibri's `env.cpp` is replaced.** Kolibri cached each thread's `JNIEnv` forever, which crashes after JNA or jni-rs
detaches a thread Kolibri saw attached (see DESIGN.md). Rex's version is
`android/api/src/main/cpp/kolibri-patches/kolibri/env.cpp`, built in two ways:

- **Desktop JVM build** (`android/api/build.gradle.kts`): `unpackKolibriCpp` unpacks Kolibri's `cpp` zip without
  `kolibri/env.cpp` and adds the `kolibri-patches` directory in its place.
- **Android build** (`android/react/src/main/cpp/CMakeLists.txt`): Kolibri for Android is a prebuilt static archive.
  CMake copies it to `libkolibri-rex.a`, deletes the `env.cpp.o` member (`ar d`), links the copy whole-archive into
  `librex-core`, and compiles the replacement `env.cpp` into `librex-core` with default visibility, as the rest of
  Kolibri is exported.

**Packages and coordinates.** Rex's own Kotlin code is in `dev.improve.rex` (and `dev.improve.rex.extra` for the
sample library); its JNI descriptors and the compiler plugin's identifiers follow. Upstream's
`io.github.expo.modules.v2` packages keep their names. The fork publishes under the Maven group `dev.improve.rex`
with upstream's artifact ids (`expo-modules-v2-gradle-plugin`, `expo-modules-v2-compiler-plugin`,
`expo-modules-v2-react`) and the version `<upstream>-rex.N`.

## Building `0.3.2-rex.N` into a local Maven repository

The version is set in `android/gradle/libs.versions.toml`: `expo-modules-v2` and `compiler-plugin`, both
`0.3.2-rex.1` today. Bump both to the next `-rex.N` for any release whose artifacts change.

`-PrexMavenRepo=<dir>` adds a file repository named `rexLocal` to every published project
(`android/build.gradle.kts`), so the publish tasks are `publishAllPublicationsToRexLocalRepository`:

```sh
cd android
./gradlew -PkotlinVersion=2.3.21 -PrexMavenRepo=<dir> -PskipHermesEnvBuild \
  :compiler-plugin:publishAllPublicationsToRexLocalRepository \
  :gradle-plugin:publishAllPublicationsToRexLocalRepository \
  :react:publishAllPublicationsToRexLocalRepository
```

This writes:

- `dev.improve.rex:expo-modules-v2-gradle-plugin:0.3.2-rex.1`;
- `dev.improve.rex:expo-modules-v2-compiler-plugin:0.3.2-rex.1-2.3.21` (the compiler plugin is published per Kotlin
  version);
- `dev.improve.rex:expo-modules-v2-react:0.3.2-rex.1`, the AAR with the `api` classes, plus its `cpp` zip
  (classifier `cpp`), which holds `rex/` and the Kolibri patch for expo-modules-core's CMake build.

A distinct version in a repository, not Gradle dependency substitution, is deliberate: the fork replaces four
different consumers (the buildscript classpath of expo-modules-core's included Gradle plugin build, the per-Kotlin
compiler-plugin classpath, each module's classpath, and the `cpp` zip CMake unpacks). A missed substitution would
silently mix Expo's `0.3.2` with the fork; a distinct version resolves the same way everywhere and cannot collide with
a cached Maven Central artifact. The repository may equally be a private Maven server.

## The expo-modules-core 59 patches

Both are `diff -ru a/ b/` against the root of the npm package `expo-modules-core@59.0.3`, applied with
`patch -p1` inside `node_modules/expo-modules-core` (or kept as a patch-package patch). They touch different files.

**Android**, `android/rex-expo-app/expo-modules-core-59.patch`, 3 files:

| File | Change |
| --- | --- |
| `android/build.gradle` | `expoModulesV2Version = "0.3.2-rex.1"`; depends on `dev.improve.rex:expo-modules-v2-react` and its `cpp` zip. |
| `android/src/main/java/expo/modules/v2/ExpoModulesV2Host.kt` | A React host serves Rex's instance of a `@RexModule` class (`RexAndroidContext.sharedInstance`) instead of creating one. |
| `expo-module-gradle-plugin/build.gradle.kts` | Adds the Rex Maven repository and depends on `dev.improve.rex:expo-modules-v2-gradle-plugin:0.3.2-rex.1`. |

The repository path in the third file (`rootDir.resolve("../../../rex/maven")`, relative to
`node_modules/expo-modules-core/expo-module-gradle-plugin`) is the example app's layout; point it at your repository.

**Apple**, `rex-apple/patches/expo-modules-core+59.0.3.patch`, 8 files, each hunk marked `Rex`:

| File | Change |
| --- | --- |
| `ios/ExpoModulesCore/Core/Modules/Module.swift` | `BaseModule.init(_detached:)`, which needs no app context, and `_attach(appContext:)`, for `@RexModule` classes that subclass Expo's `Module`. |
| `ios/ExpoModulesCore/Core/ModuleRegistry.swift` | `_SharedInstanceModule`: `register(moduleType:)` registers the type's one instance. |
| `ios/ExpoModulesCore/Core/Events/EventDispatcher.swift` | `_forward`, `_listening` and `_runListeningHooks`: events reach Rust, and the hooks follow Rex's count. |
| `ios/ExpoModulesCore/Core/ModuleHolder.swift` | The listening hooks ask that gate. |
| `ios/ExpoModulesCore/Core/AppContext.swift`, `ios/ExpoModulesCore/JS/ExpoRuntimeInstaller.swift` | Modules implemented in Rust: `expo.modules` looks a name up in Rex (`_RexRustModulesProviding`, which `RexCore/RexExpo.swift` implements) after Swift's modules, and lists both. |
| `ios/ExpoModulesCoreObjC/JS/EXJSUtils.mm`, `ios/ExpoModulesCoreObjC/include/ExpoModulesCore/EXJSUtils.h` | `EXJSUtilsReportJSError`, so a Rust module's JavaScript error reaches React Native's handler. |

To regenerate a patch (for a fix, or for a new Expo SDK):

```sh
npm pack expo-modules-core@59.0.3
mkdir -p a b
tar -xzf expo-modules-core-59.0.3.tgz -C a --strip-components=1
cp -R a/. b/
# apply the current patches to b/, or re-make each `Rex` hunk by hand on a new version, then:
for patch in android/rex-expo-app/expo-modules-core-59.patch rex-apple/patches/expo-modules-core+59.0.3.patch; do
  for f in $(awk '/^\+\+\+ /{sub("^b/", "", $2); print $2}' "$REX/$patch"); do
    diff -u --label "a/$f" --label "b/$f" "a/$f" "b/$f"
  done > "$(basename "$patch")"
done
```

(`$REX` is the Rex checkout.) On a new version, rename the Apple patch to the version, as patch-package names it.

Diff only the files each patch touches: a diff of the whole package also picks up anything else that differs.
After regenerating, rebuild the example apps (`android/rex-expo-app/create-app.sh`,
`rex-apple/examples/expo-app/expo-app.mjs`), which apply the patches.
