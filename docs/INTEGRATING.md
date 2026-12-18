# Integrating Rex

This page describes how an app consumes Rex: where each part comes from, what to apply, and what a version bump
looks like. Rex publishes nothing to a public registry yet. An app builds it from a pinned checkout.

The two example apps do every step on this page from scratch, and are the reference when this page and an app
disagree:

- `packages/dev/improve/rex/android/rex-expo-app/create-app.sh <dir>`: an Expo 59 app for Android, with a local module package and a Rust
  library.
- `rex-apple/examples/expo-app/expo-app.mjs --app <dir>`: the same for iOS (simulator).

## 1. Rex as a git submodule

Add Rex as a submodule pinned to a commit:

```sh
git submodule add <rex repository url> rex
git -C rex checkout <commit>
git add rex .gitmodules
```

Everything below refers to that checkout as `rex/`. The commit is the version: the Android artifacts, the Rust
crates, the Swift package and the expo-modules-core patches must all come from the same commit.

## 2. Android artifacts in a local Maven repository

Build Rex's fork of expo-modules-v2 into a Maven repository inside the app, under its named version (see
[UPSTREAM.md](../UPSTREAM.md)):

```sh
(cd rex && vp install)    # writes repos.gen/, upstream with Rex's changes, which the Gradle build compiles
(cd rex && ./gradlew -PkotlinVersion=2.3.21 -PrexMavenRepo="$PWD/maven" -PskipHermesEnvBuild \
  :compiler-plugin:publishAllPublicationsToRexLocalRepository \
  :gradle-plugin:publishAllPublicationsToRexLocalRepository \
  :react:publishAllPublicationsToRexLocalRepository)
```

This writes `rex/maven/dev/improve/rex/...`. Keep it out of the submodule's tracked files (it is build output), or
publish to a directory of the app's own; the patched files below must point at the same directory. A private Maven
server works the same way.

Then make the app's Gradle builds resolve it:

- **The app** (`android/build.gradle`): add the repository to both `buildscript.repositories` and
  `allprojects.repositories`, before the others:

  ```groovy
  maven { url "$rootDir/../rex/maven" }
  ```

- **expo-modules-core**: apply the patch (section 4). It sets `expoModulesV2Version = "0.3.2-rex.1"`, adds the
  repository to expo-modules-core's included Gradle plugin build, and depends on the `dev.improve.rex` artifacts.
- **`android/gradle.properties`**: `expo.core.buildFromSource=true`. The prebuilt expo-modules-core libraries were
  built against Expo's own expo-modules-v2; building from source compiles `librex-core` into the app from the
  fork's `cpp` zip, with the app's NDK (28.2.13676358 in Expo 59).
- **`MainApplication`**: start Rex before React Native, so Rust can call modules from the start and every React host
  serves the same instances:

  ```kotlin
  override fun onCreate() {
    super.onCreate()
    RexAndroidContext.start(this, ExpoModulesV2ModuleList().getModules())
    loadReactNative(this)
  }
  ```

The fork's consumer ProGuard rules keep Rex's classes and `@RexModule` members, so an R8 release build needs no
rules of its own for Rex.

## 3. Rust crates and the Swift package

**Rust**: depend on the crates by path (published as `rexc`, `rexc-buffer`, ...; code names them `rex`, `rex_buffer`). A crate that calls modules depends on `rex`, and generates its API with
`rex-codegen` in its build script ([WRITING-A-MODULE.md](WRITING-A-MODULE.md), section 12):

```toml
[dependencies]
rex = { package = "rexc", path = "../rex/crates/rexc" }
rex-buffer = { package = "rexc-buffer", path = "../rex/crates/rexc-buffer" }   # only if it declares buffer layouts

[build-dependencies]
rex-codegen = { package = "rexc-codegen", path = "../rex/crates/rexc-codegen" }
```

Build the library for each target the app ships: `aarch64-linux-android` (a `cdylib`, linked with the NDK's clang,
for example `aarch64-linux-android24-clang`), `aarch64-apple-ios` and `aarch64-apple-ios-sim` (a `staticlib`).

**Swift, with SwiftPM** (a macOS app, a command-line tool, a Node add-on): a path dependency on `rex/rex-apple`, and
the `RexCore` product (plus `RexNodeAPI` for an add-on):

```swift
dependencies: [.package(path: "rex/rex-apple")],
targets: [
  .target(name: "AppModules", dependencies: [.product(name: "RexCore", package: "rex-apple")]),
]
```

**Swift, in an Expo app** (CocoaPods): the iOS example ships `RexCore` as a local pod built from
`rex-apple/Sources/RexCore` and `Sources/RexCoreC`, with Rex's macro plugin loaded through `OTHER_SWIFT_FLAGS`:

```ruby
'OTHER_SWIFT_FLAGS' => '$(inherited) -Xfrontend -internalize-at-link ' \
  '-load-plugin-executable "${PODS_TARGET_SRCROOT}/bin/RexMacros#RexMacros" ' \
  '-Xcc -fmodule-map-file="${PODS_TARGET_SRCROOT}/RexCoreC/module.modulemap"'
```

The module pod depends on `ExpoModulesCore` and `RexCore`, vendors the Rust static library
(`s.vendored_libraries`), and sets `platforms = { :ios => '18.0' }`. `-internalize-at-link` lets dead stripping drop
the vtables of modules Rust does not use; without it every module's thunks stay in the binary. Copy
`rex-apple/examples/expo-app/module/ios/*.podspec` as the starting point. In `ios/Podfile.properties.json`, set
`"ios.deploymentTarget": "18.0"`.

## 4. The expo-modules-core patches

Both patches are against `expo-modules-core@59.0.3`, applied inside its package directory:

```sh
patch -p1 -d node_modules/expo-modules-core < rex/packages/dev/improve/rex/android/rex-expo-app/expo-modules-core-59.patch   # Android
patch -p1 -d node_modules/expo-modules-core < rex/rex-apple/patches/expo-modules-core+59.0.3.patch   # iOS
```

Apply them on every install: with patch-package, put them in `patches/` under its naming; or run them from a
`postinstall` script. The Android patch also names the Maven repository by a path relative to the package
(`../../../rex/maven`); change it there if the repository lives elsewhere. The iOS patch is needed only for Rex modules
that subclass Expo's `Module`. See [UPSTREAM.md](../UPSTREAM.md) for what each patch changes.

## 5. Autolinking

Rex adds nothing to the app's list of modules: Expo's autolinking finds Rex modules as it finds Expo modules.

- **Android.** A module package applies `expo-module-gradle-plugin` with `expoModule { v2 true }`, as any Expo
  Modules 2.0 package, and compiles its crate's `generated/android/kotlin` with the module
  ([WRITING-A-MODULE.md](WRITING-A-MODULE.md), section 2). The compiler plugin
  generates the module list (`ExpoModulesV2ModuleList`, Expo's `discoveredExpoModules()`), which
  `RexAndroidContext.start` takes. A package with a Rust crate runs cargo from Gradle per variant, before
  `merge<Variant>JniLibFolders`, and adds the `.so` to the variant's `jniLibs`; see
  `packages/dev/improve/rex/android/rex-expo-app/modules/rex-spike/android/build.gradle`.
- **iOS.** Expo's autolinking runs the expo-modules-macros binary to scan Swift sources. Replace
  `node_modules/expo-modules-macros/apple/ExpoModulesMacros` with Rex's build of it (`swift build -c release
  --product ExpoModulesMacrosTool` in `rex/repos.gen/expo-modules-macros`), which reports each `@RexModule` class to the generated
  `ExpoModulesProvider`. Each module's Swift Spec is generated from its Rust declaration
  (`rex-codegen generate`) and checked in. The autolinking scan discovers the implementing class for Expo registration.
- **Bun and Node.** Build the Swift library with `REX_NODE` and `RexNodeAPI`. Package the Rust crate’s
  `generated/rex.json` as `rex.json` beside the library, pass its location to `loadRexLibrary`, or generate a
  typed loader with `rex-node-types` from that file.
- **Without Expo.** On Apple, Rex creates each module on first use; Rust needs nothing registered. On Android, call
  `RexHost.start(discoveredExpoModules())` from `Application.onCreate`.

The Rust library is loaded by the app, not by Rex: `System.loadLibrary` on Android after Rex has started, and static
linking on iOS. Rust finds the modules by itself in both cases.

## 6. A version bump

A new Rex version is a new commit of the submodule. When its Android artifacts changed, it also has a new
`0.3.2-rex.N`:

1. In Rex: bump `expo-modules-v2` and `compiler-plugin` (in `packages/dev/improve/rex/configs/patching/codemods/expo-modules-v2-android/build-edits.ts`, the edit to
   upstream's `gradle/libs.versions.toml`) to the next
   `-rex.N`, and the version in `packages/dev/improve/rex/android/rex-expo-app/expo-modules-core-59.patch` to match. Commit.
2. In the app: move the submodule to that commit (`git -C rex fetch && git -C rex checkout <commit> && git add rex`).
3. Republish the artifacts into the local Maven repository (section 2). The old version may stay; nothing resolves it
   once the patch names the new one.
4. Reinstall `node_modules` (or reapply the patches), rebuild the Rust libraries, and run `--check` on every
   generated Rust file, which fails if a module changed without regenerating.

A new Expo SDK means new pins: see [UPSTREAM.md](../UPSTREAM.md).

## 7. Building from a clean clone

```sh
git clone --recurse-submodules <app repository url> app && cd app
npm install                                                    # or the app's package manager
# Rex's patched upstream repositories (repos.gen/)
(cd rex && vp install)
# Rex's Android artifacts
(cd rex && ./gradlew -PkotlinVersion=2.3.21 -PrexMavenRepo="$PWD/maven" -PskipHermesEnvBuild \
  :compiler-plugin:publishAllPublicationsToRexLocalRepository \
  :gradle-plugin:publishAllPublicationsToRexLocalRepository \
  :react:publishAllPublicationsToRexLocalRepository)
# expo-modules-core
patch -p1 -d node_modules/expo-modules-core < rex/packages/dev/improve/rex/android/rex-expo-app/expo-modules-core-59.patch
patch -p1 -d node_modules/expo-modules-core < rex/rex-apple/patches/expo-modules-core+59.0.3.patch
# Rex's Apple tools: the macros binary for autolinking, the macro plugin
(cd rex/repos.gen/expo-modules-macros && swift build -c release --product ExpoModulesMacrosTool)
cp rex/repos.gen/expo-modules-macros/.build/release/ExpoModulesMacrosTool node_modules/expo-modules-macros/apple/ExpoModulesMacros
(cd rex/rex-apple && swift build -c release --target RexCore)
# native projects
npx expo prebuild
# Android: Gradle builds the Rust libraries through the module packages' cargo tasks
(cd android && ./gradlew :app:assembleRelease)
# iOS: build the Rust static library, then
(cd ios && pod install && xcodebuild -workspace App.xcworkspace -scheme App -configuration Release build)
```

Toolchains: JDK 17, Android SDK 36 with NDK 28.2.13676358, Rust stable with the targets above, Xcode with Swift
6.4, CocoaPods.
