# Autolinking

An app adds a Rex module as an npm dependency, and the module is linked: its TypeScript, its Android project, its
pod and its Rust crate. The app writes no build scripts of its own. This page is the design: what the prior art does,
what Rex takes from it, and what each part of Rex does. [INTEGRATING.md](INTEGRATING.md) is the manual integration
that autolinking replaces.

What an app writes:

```jsonc
// package.json
{ "dependencies": { "@improvelabs/rex": "0.2.0", "some-rex-module": "1.0.0" } }
```

```kotlin
// android/settings.gradle(.kts): the one line, plus the plugin it brings
pluginManagement { includeBuild("../node_modules/@improvelabs/rex/android/autolinking") }
plugins { id("dev.improve.rex.autolinking") }
```

```ruby
# ios/Podfile
require File.join(File.dirname(`node --print "require.resolve('@improvelabs/rex/package.json')"`.strip), 'apple/rex_modules')
target 'App' do
  use_rex_modules!
end
```

That is all. The Rust of every module (and of the app, when it has crates) builds into one library as part of
the Gradle and Xcode builds, per ABI and per configuration, and starts before the first JavaScript lookup.

## Prior art

| Source | What it does | What Rex takes |
| --- | --- | --- |
| `expo-modules-autolinking` | A Node resolver walks the app's `package.json` dependencies recursively (dependencies, top-level devDependencies, non-optional peers; Node's lookup paths; realpaths; depth 9; the shallowest copy wins) and keeps packages with `expo-module.config.json`. A Gradle settings plugin runs `resolve --json` through `providers.exec` and includes each module's project. `use_expo_modules!` in the Podfile runs the same resolver and adds each pod not already declared in the target. Generated package lists register the modules. | The resolver's walk and its rules, a config file at the package root, a settings plugin that shells out to the resolver, and a Podfile method. |
| React Native CLI autolinking | `react-native config` emits JSON; the RN Gradle plugin's `autolinkLibrariesFromCommand` and `use_native_modules!` consume it. Podspecs call `install_modules_dependencies(s)`, a helper the Podfile defines. | One JSON command consumed by Gradle and CocoaPods. Module podspecs call a helper (`rex_module_dependencies(s)`) defined by the Podfile's `require`. |
| Tauri mobile plugins | The plugin crate's `build.rs` declares its Android and iOS halves (`links` required). The app's Gradle and Xcode projects call the Tauri CLI to build the Rust. | The native build calls the CLI to build Rust (`rex rust build`). Rex keeps the native halves in the npm package rather than in `build.rs`, because Gradle and CocoaPods find packages through npm. |
| Mozilla `rust-android-gradle` | A `cargoBuild` task per ABI with the NDK toolchain from AGP, wired into `merge*JniLibFolders`. | Per-variant Gradle tasks that take the NDK from AGP and hand AGP a generated `jniLibs` directory. |
| Application Services megazord | One `cdylib` crate depends on every component and `pub use`s them, so the app ships one Rust library with one copy of std and of shared crates. | The generated link crate. |
| `cargo-ndk` | Sets `CARGO_TARGET_<TRIPLE>_LINKER`, `CC_<triple>` and `AR_<triple>` to the NDK's `<triple><api>-clang`, and `-z max-page-size=16384`. | The same environment, set by `rex rust build`, so `cargo-ndk` is not a prerequisite. |
| uniffi-bindgen-react-native | Generates a Turbo Module and builds Rust per platform from a config file. | Ideas only (MPL): nothing is copied. |

## The module config: `rex-module.config.json`

A package is a Rex module when it has `rex-module.config.json` at its root, next to `package.json`:

```json
{
  "crate": "rust",
  "start": "start",
  "android": { "project": "android" },
  "apple": { "podspec": "ios/Greeter.podspec" }
}
```

- `crate`: the directory of the module's Rust crate (its `src/rex.rs` declares the modules). Optional: a module can be
  Kotlin and Swift only.
- `start`: optional name of a `pub fn()` at the crate root, called once when the app's Rust library starts.
- `android.project`: the Android library project, relative to the package. `apple.podspec`: the module's podspec.
- An unknown key is an error, so a typo is not silently ignored. The file is validated with zod.

A Rex module is usually also an Expo module: its Kotlin and Swift halves are Expo Modules 2.0 modules, and its
`expo-module.config.json` lets Expo autolinking register them. Rex autolinking includes a module's Android project
or pod only when nothing (Expo, or the app itself) has included it already, so both work together and either works
alone.

TypeScript: a module's crate sets `typescript-dir` in `[package.metadata.rex]`, and the package exports the
generated `.gen.ts` files like any other source. Nothing about JavaScript needs linking.

## The app config: `"rex"` in `package.json`

Every key is optional.

```json
{
  "rex": {
    "autolinking": { "exclude": ["some-module"], "localModules": "modules" },
    "link": { "library": "rex_app", "crates": ["rust/core"], "dir": ".rex/link", "autoStart": true }
  }
}
```

- `autolinking.exclude`: package names to leave out. `autolinking.localModules`: a directory of modules that are not
  npm dependencies (default `modules`, as Expo's local modules).
- `link.library`: the name of the app's one Rust library (`librex_app.so`, `librex_app.a`).
- `link.crates`: the app's own crates, linked with the modules.
- `link.dir`: where the link crate is generated.
- `link.autoStart`: start the library automatically (default). With `false` the app calls `RexLink.start()`.

## The resolver

`rex autolinking resolve [--platform android|apple] [--json]` prints the modules, in the order of Expo's walk:
dependencies first, then top-level devDependencies, then peers that are not optional. A dependency is found with
Node's own lookup paths, and its realpath is used, so pnpm, Bun's isolated installs and workspaces all work. When two
copies of a module are reachable, the shallowest wins and the others are reported as duplicates. Local modules come
first and override npm modules of the same name.

Each module's entry names its package, version, root, crate (with the crate's library name, read from its
`Cargo.toml` with smol-toml), start hook, Android project and podspec. The output also names Rex's own paths: the
Rust crates, the Maven repository, the Apple sources and the macro plugin. The Gradle plugin and the Podfile use the
JSON and nothing else.

`rex autolinking verify` checks the same tree and fails on: a module config that does not validate, a duplicate
module, a crate whose `rex` dependency is not the `rex` registry (below), a crate whose generated files are out of
date, and a module that needs a different `@improvelabs/rex` than the app's.

## Rust: the link crate

`rex autolinking link` writes the link crate to `link.dir` (default `.rex/link`), from the resolved modules and
`link.crates`. This is Mozilla's megazord:

- `Cargo.toml`: `crate-type = ["cdylib", "staticlib"]`, a path dependency on each module crate and app crate, its
  own `[workspace]`, and `[patch.rex]` entries that point `rex` (and every module crate) at its path.
- `src/lib.rs`: `pub use` of every crate, and `rex_link_start()`. That function registers the Rust-implemented
  JavaScript modules (each `#[rex::module]` type of a `rex.json` entry with `"implementation": "rust"`) with one
  `rex::js::register` call, then calls each `start` hook. On Android, it also exports
  `Java_dev_improve_rex_link_RexLink_nativeStart`.
- `.cargo/config.toml`: the `rex` registry (below).

The generated crate is a build product: `.rex/.gitignore` keeps only `link/Cargo.lock`, which the app commits so its
Rust dependencies are locked like its npm ones.

**How a module crate depends on Rex.** crates.io's `rex` belongs to someone else, so Rex's crates come from the npm
package. A relative path cannot express this, because it differs between the module's own repository
(`../node_modules/@improvelabs/rex/rust/rex`) and an app where npm hoisted the module
(`../../@improvelabs/rex/rust/rex`). A git dependency makes every build fetch Rex. A module crate therefore names a
registry:

```toml
[dependencies]
rex = { version = "*", registry = "rex" }
```

The `rex` registry does not exist. `.cargo/config.toml` (written by `rex new` in a module, and by `rex autolinking
link` in the link crate) defines it and replaces it with an empty directory source, so Cargo never touches the
network for it. Each workspace root then supplies the crate with `[patch.rex]`. In the link crate that is the app's
installed `@improvelabs/rex`. In a module's own repository it is the module's `node_modules` copy, in the crate's
`Cargo.toml`. Cargo ignores `[patch]` in a crate that is a dependency. Rex's version comes from npm alone (the
module's `peerDependencies`), so the version requirement is `*`. Module crates that depend on other module crates
name the same registry, and the link crate patches them too. This was tested with and without network access.

**Building.** `rex rust build --platform android|apple` builds the link crate:

- Android: `--abis`, `--ndk`, `--min-sdk` and `--profile` come from Gradle. The NDK environment is cargo-ndk's,
  plus `-C link-arg=-Wl,-z,max-page-size=16384` for 16 KB pages. The output is `<out>/<abi>/lib<library>.so`, ready
  to be a `jniLibs` directory.
- Apple: Xcode's `PLATFORM_NAME`, `ARCHS` and `CONFIGURATION` choose the targets (`aarch64-apple-ios`,
  `aarch64-apple-ios-sim`, `x86_64-apple-ios`, `aarch64-apple-darwin`, `x86_64-apple-darwin`). One static library
  per platform is merged with `lipo`.
- The artifact paths come from Cargo's `--message-format=json-render-diagnostics`, not from guessing `target/`
  layouts. Cargo's own incremental build is the incrementality: Gradle and Xcode run the task, and an unchanged
  crate costs one Cargo no-op.
- `--profile debug` uses Cargo's `dev` profile, and `release` its `release` profile. Gradle maps debuggable variants
  to `debug`, and Xcode maps `Debug` to `debug`.

**Per-module test libraries.** `rex rust build --module <package>` builds a link crate with only that module, as
`lib<crate>_test.so`, for instrumented tests that load one module's Rust. The Gradle property
`rex.android.testModules=<package>,...` adds them to the `androidTest` variant.

## Android: the Gradle plugin

`android/autolinking` in the npm package is an included build (Groovy, Gradle's own `java-gradle-plugin`; it has no
compile dependency on AGP, so it works with whichever AGP the app uses). Its settings plugin
`dev.improve.rex.autolinking` does the following:

1. Runs `rex autolinking resolve --platform android --json` through `providers.exec`, with the resolver's inputs
   (`package.json` files and module configs) as configuration inputs.
2. Includes each module's Android project as `:<package name>`, unless a project with that directory is already
   included (Expo includes Expo modules itself). It also includes `:rex-link`, a small Android library in the
   package that loads the app's library at startup.
3. Adds the package's Maven repository (`android/maven`, the Rex runtime artifacts) to the build's repositories.
4. Applies the app plugin to the application project (`rex.android.appProject`, default `:app`).

The app plugin adds `implementation(project(...))` for each included module and for `:rex-link`. For each variant it
registers `buildRexRust<Variant>`, which runs `rex rust build` with the NDK directory and `minSdk` from AGP and the
ABIs from `rex.android.abis`, else `reactNativeArchitectures`, else `arm64-v8a`. The task's output goes to
`variant.sources.jniLibs.addGeneratedSourceDirectory`, so AGP packages and strips it like any other `.so`. Its inputs
are the crates' sources and manifests, so Gradle skips it when no Rust changed.

`:rex-link` declares a `ContentProvider` (merged into the app's manifest) that runs before `Application.onCreate`. It
calls `RexLink.start()`, which loads `libexpo-modules-v2.so` when the link registers JavaScript modules, then
`System.loadLibrary(<library>)`, then `nativeStart()`. The library name and the switch reach it as manifest
placeholders that the app plugin sets. With `link.autoStart: false` the provider is disabled, and the app calls
`RexLink.start(context)` itself.

**Why a prebuilt Maven repository and not Rex's Android sources as an included build.** Expo ships
expo-modules-core as a Gradle project. Rex's fork of expo-modules-v2 does not fit that: its build needs CMake and
the NDK, it publishes the Kotlin compiler plugin once per Kotlin version (the app picks by its Kotlin), and
expo-modules-core consumes it by Maven coordinates, including the `cpp` classifier archive. The release workflow
builds the repository once and the package ships it under `android/maven`. This is what React Native did until 0.71.
The Kotlin and C++ sources ship too (for debuggers), but are not built.

## Apple: the CocoaPods hook

`apple/rex_modules.rb` defines two methods.

`use_rex_modules!` (in a target):

- runs `rex autolinking resolve --platform apple --json`;
- adds `pod 'RexCore', :path => <package>/apple` (Rex's runtime, its C module and the JSI bridge) and each
  module's pod, skipping pods the target already declares (Expo's `use_expo_modules!` may run before or after it);
- generates `.rex/apple/RexLink.podspec` and adds it. That pod has a script phase (before compile) that runs `rex rust
  build --platform apple` and writes `.rex/apple/lib/<platform>/lib<library>.a`. Its `user_target_xcconfig` links
  that library. Its one Objective-C class's `+load` calls `rex_link_start()` (CocoaPods' `-ObjC` keeps the class).

`rex_module_dependencies(s)` (in a module's podspec) adds `RexCore` and the Swift flags every Rex module needs: the
`RexMacros` macro plugin and the `RexCoreC` module map. It is defined only when the Podfile required the hook, as
React Native's `install_modules_dependencies`. A podspec checks for it with `defined?`.

macOS uses the same hook (CocoaPods `platform :osx`). SwiftPM integration is deferred: React Native and Expo apps
build with CocoaPods. SwiftPM would be a build-tool plugin calling `rex rust build` with the same environment.

## The CLI: `rex`

| Command | What it does |
| --- | --- |
| `rex generate [crate]` | Runs rex-codegen on one crate, or on every app and local-module crate with `--all`. |
| `rex check [crate]` | Fails when generated files are out of date (`--all` as above). |
| `rex explain <code>` | Explains a diagnostic (`REX0203`). |
| `rex new <name>` | Scaffolds a module package with Rust, Kotlin, Swift and TypeScript halves, in the manner of `create-expo-module`. |
| `rex autolinking resolve` | Prints the modules (`--platform`, `--json`). |
| `rex autolinking verify` | Checks them (above). |
| `rex autolinking link` | Writes the link crate. |
| `rex rust build` | Builds the link crate for a platform (and writes it first). |
| `rex cargo <args>` | Runs Cargo in a module or app with the `rex` registry configured. Only needed where no `.cargo/config.toml` exists. |

The CLI is TypeScript built to JavaScript in the package, so it runs under Node and Bun, with citty for arguments,
zod for the config files and smol-toml for `Cargo.toml`. It finds `rex-codegen` from `REX_CODEGEN`, then the
platform package, then a `cargo build` of the package's own `rust/rex-codegen`, so an unsupported platform still
works.

## Package layout and versioning

One npm package, `@improvelabs/rex`, carries everything, so one npm version pins Kotlin, Swift, Rust and TypeScript
together. The Node host that `@improvelabs/rex` already was stays in it. The CLI and the host share a name and a
version, and a module package needs exactly one peer dependency.

```
@improvelabs/rex/
  src/            JavaScript runtime (Node host, typegen) and the autolinking library
  bin/rex.js      the CLI (also rex-node-types)
  android/
    autolinking/  Gradle included build (settings and app plugins)
    link/         :rex-link
    maven/        Rex runtime artifacts (dev.improve.rex), built by the release workflow
  apple/
    rex_modules.rb, RexCore.podspec, RexCore/ RexCoreC/ rex-jsi/ RexExpoJSI/, bin/RexMacros (darwin)
  rust/           rex, rex-macros, rex-buffer, rex-decl, rex-codegen (sources, its own workspace)
  templates/      rex new
```

`rex-codegen` ships prebuilt in `@improvelabs/rex-<os>-<cpu>` packages (darwin-arm64, darwin-x64, linux-x64,
linux-arm64, win32-x64), which are `optionalDependencies` with `os`, `cpu` and `libc` fields, like
`apple/platforms/*`. They share the main package's version.

Versioning: semver on the npm version, which the release workflow writes into every platform package. The Rust
crates keep their own `version` fields, because a module's requirement is `*` and npm resolves the version. The
Maven artifacts keep Rex's `dev.improve.rex` version (`UPSTREAM.md`), because expo-modules-core's patch names it.

Release: `.github/workflows/release.yml` runs on a `v*` tag. It builds rex-codegen on each platform's runner, the
Android Maven repository and RexMacros on macOS, stages the packages with `bun scripts/package.ts`, and runs
`npm publish --provenance` for the platform packages and then the main one, with the `NPM_TOKEN` secret.

## Decisions to revisit

- The package name and the single-package layout (a separate `@improvelabs/rex-cli` would split one version into two).
- Shipping the Android runtime as a Maven repository in the package, rather than publishing it to Maven Central.
- `rex = { version = "*", registry = "rex" }` in module crates. If Rex claims a crates.io name later, this becomes a
  normal dependency and the patch remains for development.
- SwiftPM.
