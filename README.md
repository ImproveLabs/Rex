# Rex

Expo Modules for Rust. Write a Swift or Kotlin class the way you write an Expo Modules 2.0 module, and call it from Rust.

```swift
@RexModule
public final class Clipboard {
  @Rust func read() -> String? { UIPasteboard.general.string }
  @Rust func write(text: String) { UIPasteboard.general.string = text }
  @Rust func pick() async throws -> URL { … }
  @Event var changed: (ClipboardChange) -> Void
}
```

```kotlin
@RexModule
class Clipboard {
  @Rust fun read(): String? = …
  @Rust fun write(text: String) { … }
  @Rust suspend fun pick(): Uri = …
  @Event val changed = event<ClipboardChange>(onStartObserving = { … }, onStopObserving = { … })
}
```

```rust
let clipboard = rex::modules().clipboard;
let text = clipboard.read()?;
let url = clipboard.pick().await?;
let _subscription = clipboard.changed().subscribe(|change| …);
```

Rex is a fork of Expo Modules 2.0. Expo's code takes JavaScript to native; in Rex the caller is Rust:
- `apple/` is [expo/expo-modules-macros](https://github.com/expo/expo-modules-macros): the Swift macros and the scanner.
- `android/` is [expo/expo-modules-v2-android](https://github.com/expo/expo-modules-v2-android): the Kotlin compiler plugin, the runtime and Kolibri, its JNI layer.

Both are imported with their history, so upstream changes can be merged in (see UPSTREAM.md). The API copies Expo's;
only `@ExpoModule` → `@RexModule` and `@JS` → `@Rust` change. The JavaScript layer (JSI) is replaced by a Rust one.

Status: imported, not yet adapted. See DESIGN.md and PLAN.md.

Expo's code is MIT-licensed; see NOTICE.
