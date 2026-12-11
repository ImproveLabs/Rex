# Rex design

Rex is Expo Modules 2.0 with Rust as the caller. A module author writes the same annotated Swift or Kotlin class an Expo
module author writes; Rex generates the glue, and Rust calls the module through a typed, generated API.

## What stays Expo's

The author-facing API is Expo's, renamed:

| Expo | Rex |
| --- | --- |
| `@ExpoModule` | `@RexModule` |
| `@JS` (func, property, init) | `@Rust` |
| `@Event`, `@Record`, `@Union`, `@SharedObject` | same names |
| `didStartListening` / `didStopListening` (Swift), `event(onStartObserving:, onStopObserving:)` (Kotlin) | same |
| `async throws` (Swift), `suspend` and `Promise<T>` (Kotlin) | same; Rust sees `async fn … -> Result` |
| `appContext`, `currentActivity`, `androidContext` | same |
| `expo-module.config.json` | `rex-module.config.json` |

Reused, not rewritten:
- **Apple** (`apple/`, from expo-modules-macros):
  - the swift-syntax macros, with their diagnostics, Fix-Its and the type checks for each boundary type;
  - the `scan-exports` scanner, whose versioned JSON manifest describes every member (parameters, result type tree,
    `async`, `throws`, name);
  - `swift:expand` / `swift:check`.
- **Android** (`android/`, from expo-modules-v2-android):
  - the K2 compiler plugin (FIR diagnostics, IR codegen of the static trampolines, record codecs, module discovery);
  - the Kotlin runtime and converters;
  - Kolibri, the C++ JNI layer: cached ids, the pointer passed as the first argument, explicit env, and a per-thread binary
    buffer for strings, lists and maps.

## What Rex replaces: the JavaScript side

Expo's generated glue ends in JSI. Rex ends it in a Rust host.

- **Apple.**
  - The macros emit registration into Expo's Swift runtime (`expo-modules-core/ios`: `AppContext`, `Module`,
    `JavaScriptObject`, converters), which lives in expo/expo, not in `apple/`.
  - Rex adds `apple/RexCore`, a Swift runtime with the same names minus JSI.
  - Each module's decorate step fills a table of `@convention(c)` entry points that Rust reads through one `@_cdecl`
    symbol per module.
  - Primitives cross as C values. Strings, records and lists cross in Kolibri's tagged binary format, so both platforms
    share one codec.
- **Android.**
  - `android/react` and `api/src/main/cpp/expo-modules-v2/jsi` are the JSI binding. Rex replaces them with a C API over
    Kolibri, `rex_android.h`: register, call by member id with a buffer, complete, emit.
  - Rust links that through a `-sys` crate.
- **Rust** (`rust/`):
  - `rex`, the runtime: module registry, calls, async completion (dropping the future cancels the native task), and event
    subscriptions that drive the start/stop hooks;
  - `rex-codegen`, which reads the Swift and Kotlin manifests and writes a typed Rust API that is checked in and verified
    with `--check`;
  - `rex-cli`: `scaffold`, `generate`, `check`.

## One Rust API from two declarations

A module may be written for Apple, for Android, or for both. `rex-codegen` normalizes both manifests (`Double`↔`f64`,
`async throws`↔`suspend`, optionals) and merges them:
- a member present on both platforms is a plain method;
- a member on one platform only is a `#[cfg(target_os = …)]` method;
- a signature mismatch fails generation, naming both locations.

An optional Rust contract, `#[rex::contract] trait Clipboard { … }`, requires a module on both platforms. Each module also
gets a generated Rust trait with a `Mock…` implementation, so Rust tests run without Swift or Kotlin.

Expo has no such cross-check yet: its TypeScript types come from Swift alone.

## Lifetime

- Generated autolinking creates every module at app start, before Rust's code runs: the Application on Android, the app
  delegate on Apple.
- Rust's entry point receives the registry (`rex::start(|modules| …)`), so a module is never `None` and nothing calls
  before registration.
- A module is born with its event emitter. Emitting with no subscribers is a no-op; `isObserved` tells the module whether
  anyone listens.
- Swift and Kotlin modules may hold any platform state they need.

## Integration with VRCode

VRCode consumes Rex as follows:
- the Rust crates as a git or path dependency;
- the Gradle plugin and runtime;
- the SwiftPM package.

Its `#[vrcode_platform::platform]` traits, UniFFI platform bindings, the attach handshakes and android-shims are replaced
by Rex modules. TypeScript-to-Rust (ubrn) is unchanged.
