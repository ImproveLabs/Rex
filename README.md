# Rex

Rex is a fork of Expo Modules 2.0. You write one Swift or Kotlin module class, as you would write an Expo module, and
call it from:

- TypeScript on Hermes, through Expo, exactly as an Expo module;
- TypeScript on Bun or Node, through a Node-API half that the Swift macros generate (Apple only);
- Rust, with no JavaScript engine in the process, through a typed API generated from the module's manifest.

`@RexModule` is a superset of Expo's `@ExpoModule`. Members marked `@Rex` are callable from JavaScript and from Rust;
members marked `@JS` stay JavaScript-only, as in Expo. Shared logic lives in Rust; the Kotlin and Swift classes may
hold platform state.

The first consumer is VRCode, a spatial terminal app.

## Example

The same module, declared once per platform:

```swift
import RexCore
import Synchronization

@RexRecord
public struct Tick {
  var count: Int = 0
  var label: String = ""
}

@RexModule
public final class Counter {
  private let count = Mutex(0)

  @Rex func add(a: Int32, b: Int32) -> Int32 { a &+ b }

  @Rex func increment(by step: Int) -> Int {
    let value = count.withLock { $0 += step; return $0 }
    ticked(Tick(count: value, label: "increment"))
    return value
  }

  @Rex func settle(delayMs: Int) async throws -> Int {
    try await Task.sleep(for: .milliseconds(delayMs))
    return count.withLock { $0 }
  }

  @Event var ticked: (Tick) -> Void
}
```

```kotlin
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.delay

@Record
data class Tick(val count: Long, val label: String)

@RexModule(name = "Counter")
class CounterModule : Module() {
  private val count = AtomicLong()

  @Event
  val onTicked = event<Tick>()

  @Rex fun add(a: Int, b: Int): Int = a + b

  @Rex fun increment(step: Long): Long =
    count.addAndGet(step).also { onTicked.emit(Tick(it, "increment")) }

  @Rex suspend fun settle(delayMs: Long): Long {
    delay(delayMs)
    return count.get()
  }
}
```

One Rust call site compiles for both platforms. `rex-codegen` reads both manifests, checks that the two declarations
agree (Swift `Int` and Kotlin `Long` are both `i64`), and writes one struct:

```rust
fn run() -> rex::Result<()> {
    let counter = Counter::try_get()?;          // rex::Bound<Counter>
    let sum = counter.add(1, 2)?;               // rex::Result<i32>
    let _subscription = counter.on_ticked(|tick: rex::Result<Tick>| {
        if let Ok(tick) = tick {
            println!("{} {}", tick.count, tick.label);
        }
    })?;
    counter.increment(sum as i64)?;
    let call: rex::AsyncCall<i64> = counter.settle(10); // already started; dropping it cancels
    let settled = rex::block_on(call)?;
    assert_eq!(settled, 3);
    Ok(())
}
```

From TypeScript the module is an ordinary Expo module object:

```ts
// Hermes, through Expo
import { requireNativeModule } from "expo";
const counter = requireNativeModule("Counter");

// Bun or Node, through the generated Node half (macOS)
import { loadRexLibrary } from "@improvelabs/rex";
const counter = loadRexLibrary("./libCounter.dylib").module("Counter");

counter.addListener("ticked", (tick) => console.log(tick.count));
await counter.settle(10);
```

`rust/rex-counter` is the smallest real instance of this: `Adder::try_get()?.add(1, 2)`, against a Swift `Adder` and a
Kotlin `AdderModule`, compiled for both targets from one generated file.

## Layout

| Path | What |
| --- | --- |
| `apple/` | Expo's [expo-modules-macros](https://github.com/expo/expo-modules-macros), imported with history (macros and the `scan-exports` scanner). |
| `android/` | Expo's [expo-modules-v2-android](https://github.com/expo/expo-modules-v2-android), imported with history (K2 compiler plugin, runtime, Gradle plugin). Rex's Android code is in `dev.improve.rex` inside it, and `android/api/src/main/cpp/rex/` holds `librex-core`, the C ABI Rust calls. |
| `rex-apple/` | Rex for Swift: the `@RexSpec`, `@RexModule`, `@RexRecord` and `@RexUnion` macros (the generated Swift uses them), the `RexCore` runtime, the `rex-apple-scan` manifest scanner (for Bun and Node), the `RexNodeAPI` Node half, examples and check scripts. |
| `rust/rex` | The Rust runtime: one crate, an Apple backend and an Android (JNI) backend chosen by the target. |
| `rust/rex-codegen` | Reads the Apple and Android manifests and writes one typed Rust API. Library and CLI. |
| `rust/rex-buffer` | Zero-copy shared buffers: layouts declared in Rust, generated Kotlin and Swift views. |
| `rust/rex-counter` | One call site, both platforms. |
| `rust/rex-apple-fixture`, `rust/rex-android-testkit` | The Rust end-to-end tests for each platform. |
| `hosts/node/` | `@improvelabs/rex`: loads a Swift Rex library in Bun or Node, and generates TypeScript types. |

## Requirements

| | |
| --- | --- |
| Apple | iOS 18, macOS 15. Swift 6.4, swift-syntax 604. Rex builds in Swift 6 language mode; a module target may use Swift 5 or 6 mode. |
| Android | minSdk 24 (the `expo-modules-v2-react` AAR). Kotlin 2.3.21, NDK 28.2.13676358 in an Expo 59 app, JDK 17, AGP 9.2.1. |
| Expo | Expo SDK 59: expo-modules-core 59.0.0, expo-modules-macros 0.48.0, expo-modules-v2-android v0.3.2 (Kolibri 0.3.2), React Native 0.89.0. |
| Rust | Stable. Tested targets: `aarch64-apple-darwin`, `aarch64-apple-ios-sim`, `aarch64-linux-android`. |
| Bun / Node | Bun 1.4.5 or later, Node 26 or later (macOS only). |

Rex's Android fork is published under the Maven group `dev.improve.rex` with Expo's artifact ids and the version
`0.3.2-rex.1`. It is not on Maven Central; build it into a local Maven repository (see [UPSTREAM.md](UPSTREAM.md)).

## Documentation

- [docs/WRITING-A-MODULE.md](docs/WRITING-A-MODULE.md): a tutorial, from a module to calls from Rust and Bun.
- [docs/INTEGRATING.md](docs/INTEGRATING.md): consuming Rex in an app.
- [DESIGN.md](DESIGN.md): the architecture, and every place Rex departs from Expo and why.
- [REX.md](REX.md): the design spec for the next shape of Rex, where a module is declared in Rust and Kotlin and
  Swift implement a generated Spec. Not implemented yet.
- [UPSTREAM.md](UPSTREAM.md): the pinned Expo versions, Rex's changes inside Expo's trees, and how to merge upstream.
- [docs/STATUS.md](docs/STATUS.md): what is verified, and how.
- [PLAN.md](PLAN.md): future work.
- [hosts/node/README.md](hosts/node/README.md): the Bun and Node host.

## License

MIT, Copyright (c) 2026 Improve Labs. The code imported from Expo in `apple/` and `android/` is MIT-licensed by Expo
and keeps its LICENSE files; see [NOTICE](NOTICE).
