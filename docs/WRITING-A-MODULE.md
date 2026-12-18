# Writing a Rex module

This walks through one module from its Rust declaration to its Swift and Kotlin implementations and to calls from
Rust and from Bun or Node. A Rex module is an Expo Modules 2.0 module with one more caller, so everything Expo's
documentation says about `@ExpoModule`, `@JS`, records and enums still holds. This page covers what Rex adds; the
design is in [REX.md](../REX.md).

## 1. A Swift module

A crate's Rex modules are `src/rex.rs`. Declare and re-export the module in `src/lib.rs`.

```rust
// src/lib.rs
mod rex;
pub use rex::*;
```

```rust
// src/rex.rs
#[derive(Debug, Clone, PartialEq, Default, rex::Record)]
pub struct ClipItem {
    pub text: String,
    pub tags: Vec<String>,
    pub score: Option<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, rex::Enum)]
pub enum ClipFormat {
    Plain,
    Rich,
}

#[rex::module(swift = "Clipboard")]
pub trait Clipboard {
    fn read(&self) -> Option<String>;
    fn write(&self, text: &str);
    fn format(&self, text: &str) -> ClipFormat;
    fn round_trip(&self, item: &ClipItem) -> ClipItem;
    #[rex(get)]
    fn ready(&self) -> bool;
}
```

`rex-codegen generate --manifest-path <crate>/Cargo.toml` writes, into the Swift target named by the crate's
`[package.metadata.rex] swift-dir`, one `<Module>Spec.swift` per module and one `<Crate>Types.swift` for the records and
enums. Those files are checked in; `rex-codegen check` fails when one is stale. A crate has one `swift-dir`, so
modules that live in different Swift targets are declared in different crates.

The generated Spec is a protocol carrying `@RexSpec`:

```swift
// ClipboardSpec.swift, generated
@RexSpec(name: "Clipboard", implementation: Clipboard.self, fingerprints: [...], events: [], observed: [], rs: [])
nonisolated public protocol ClipboardSpec: RexModuleSpec {
  func read() throws -> String?
  func write(text: String) throws
  func format(text: String) throws -> ClipFormat
  func roundTrip(item: ClipItem) throws -> ClipItem
  var ready: Bool { get }
}
```

The module is the class that implements it. Depend on the `RexCore` product of the `rex-apple` package and import
it:

```swift
import RexCore
import Synchronization

@RexModule
public final class Clipboard: ClipboardSpec {
  private let text = Mutex<String?>(nil)

  public func read() -> String? { text.withLock { $0 } }

  public func write(text value: String) {
    text.withLock { $0 = value }
  }

  public func format(text value: String) -> ClipFormat {
    value.hasPrefix("<") ? .rich : .plain
  }

  public func roundTrip(item: ClipItem) -> ClipItem { item }

  public var ready: Bool { true }
}
```

- `@RexSpec` writes every half of the module from the protocol: the vtable and C thunks Rust calls, the Node-API
  half under `REX_NODE`, Expo's JavaScript half (Expo's own macro run over the requirements), the emit functions of
  its events and their listener hooks. `@RexModule` registers the class and exports `rex_apple_<Class>_vtable`.
- A member is called from any thread, concurrently with JavaScript's calls, so the module's state must be
  thread-safe (`Mutex`, atomics, or an actor behind an async member).
- Every requirement `throws`; an implementation that can't fail leaves `throws` out, as Swift allows. A property is
  `{ get }` and can't throw.
- A member or property Rust doesn't declare is not part of the module: a `@RexModule` class without a Spec, a
  hand-written `@Rex` member and an `@Event` property are compile errors that say to declare it in Rust. A member
  only JavaScript calls is an Expo `@JS` member on the class (section 3).
- The class may subclass Expo's `Module`; `@RexModule` then keeps Expo's `definition()` working.

The Spec is `nonisolated`, so a target built with `-default-isolation MainActor` compiles it unchanged; write
`nonisolated` on the class's members there, as an Expo module author does. The module's target may build in Swift 5
language mode (`swiftSettings: [.swiftLanguageMode(.v5)]`); RexCore and the macros keep Swift 6 mode in their own
package, and the expansions compile and behave the same in either mode (`rex-apple/scripts/check-swift5.mjs`). The
thread-safety rule above still holds: Swift 5 mode only stops the compiler from checking it.

## 2. A Kotlin module

A Kotlin module is declared in Rust and implemented in Kotlin (REX.md, section 4). The declaration is a trait in the
crate that calls the module:

```rust
// src/rex.rs
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct ClipItem {
    pub text: String,
    pub tags: Vec<String>,
    pub score: Option<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq, rex::Enum)]
pub enum ClipFormat {
    Plain,
    Rich,
}

#[rex::module(kotlin = "dev.example.clipboard.ClipboardModule")]
pub trait Clipboard {
    fn read(&self) -> Option<String>;
    fn write(&self, text: &str);
    fn format(&self, of: &str) -> ClipFormat;
    fn round_trip(&self, item: &ClipItem) -> ClipItem;
    #[rex(get)]
    fn ready(&self) -> bool;
}
```

`rex-codegen generate --manifest-path <crate>/Cargo.toml` writes the crate's Kotlin into `generated/android/kotlin` (or the
`kotlin-dir` of `[package.metadata.rex]`): the abstract `ClipboardSpec`, the records and enums in `Types.kt`, and a
`fun interface` per closure signature in `Callbacks.kt`. Add that folder to the module package's sources
(`android.sourceSets.main.java.srcDirs += '<crate>/generated/android/kotlin'`); the package is an Expo Modules 2.0 package
(`expoModule { v2 true }`; the plugins resolve from Rex's `dev.improve.rex` artifacts, see
[INTEGRATING.md](INTEGRATING.md)). The implementation extends the Spec:

```kotlin
import dev.improve.rex.RexModule

@RexModule
class ClipboardModule : ClipboardSpec() {
  @Volatile private var text: String? = null

  override fun read(): String? = text

  override fun write(text: String) {
    this.text = text
  }

  override fun format(of: String): ClipFormat = if (of.startsWith("<")) ClipFormat.RICH else ClipFormat.PLAIN

  override fun roundTrip(item: ClipItem): ClipItem = item

  override val ready: Boolean get() = true
}
```

- The module's name is the Spec's (`@RexSpec(name = "Clipboard")`); `@RexModule` takes only `classes` and `views`.
  Rex's annotations are in `dev.improve.rex`; everything else is Expo's `io.github.expo.modules.v2`.
- The compiler plugin binds every Spec member (Rust's member table, its JNI trampolines and Expo's JavaScript binding)
  to the class's override. Each member's fingerprint and JNI shape are pinned in the Spec (`@RexPin`); if the Kotlin
  types would cross differently, the build fails (`REX_SPEC_TRANSPORT`).
- `@Rex` and `@RexPin` appear only in a generated Spec, and events are declared there (section 6): written in the
  implementation they are an error (`REX_MEMBER_OUTSIDE_SPEC`). A `@RexModule` class that extends no Spec is an
  error too (`REX_MODULE_WITHOUT_SPEC`). To change what Rust can call, edit the declaration and generate again.
- A `#[rex(get, set)]` property is a Kotlin `var`; Rust gets `counter()` and `set_counter(value)`.
- `#[rex(name = "…")]` renames a member for Kotlin and JavaScript.

## 3. `@Rex` and `@JS`

| | `@Rex` | `@JS` |
| --- | --- | --- |
| JavaScript (Hermes through Expo) | yes, Expo's own binding | yes |
| Bun and Node (Apple) | yes | no |
| Rust | yes | no: only the declaration's members are, so the expanded API has no method for it |
| Types | only types that have a Rust form | any Expo type, including `JavaScriptValue` |
| Threads | callable from any thread | Expo's rules (`JavaScriptActor` on Apple) |

On Apple the left column is a member the Rust trait declares, which the class implements from its Spec; a
`@JS` member is written on the `@RexModule` class itself, and Expo's macro expands it there. A member declared
`#[rex(rs)]` (or a module declared `rs`) is left out of Expo's half and of Bun and Node: only Rust calls
it. Both kinds of member live on the same instance, so a `@JS` member sees the state the Spec's members set.

## 4. Types

| Swift | Kotlin | Rust |
| --- | --- | --- |
| `Bool` | `Boolean` | `bool` |
| `Int8`…`Int64`, `UInt8`…`UInt64` | (no 8/16-bit, no unsigned: see below) | `i8`…`i64`, `u8`…`u64` |
| `Int32` | `Int` | `i32` |
| `Int` | `Long` | `i64` |
| `Float`, `Double` | `Float`, `Double` | `f32`, `f64` |
| `String` | `String` | `&str` in, `String` out |
| `Data` | `ByteArray` | `&[u8]` in, `Vec<u8>` out |
| `URL`, `Date` | | `rex::Url`, `rex::Date` |
| `T?` | `T?` | `Option<T>` |
| `[T]`, `Set<T>` | `List<T>` | `&[T]` in, `Vec<T>` out |
| | `IntArray`, `LongArray`, `FloatArray`, `DoubleArray`, `BooleanArray` | `&[i32]`, `&[i64]`, `&[f32]`, `&[f64]`, `&[bool]` |
| `[String: V]` | `Map<String, V>` | `HashMap<String, V>` |
| `@RexRecord struct` | `@Record class` | a struct (`Debug, Clone, PartialEq`, plus `Default` from Swift) |
| `RexEnum` (raw `String` or integer) | `enum class … : Enumerable` | an enum with `raw_value()`, passed by value |
| `@RexUnion enum` | `@Union sealed interface` with `@Tag`, or `@RexUnion` | an enum |
| `RexBuffer` | `RexBuffer` | `rex::RexBuffer` (section 9) |
| | `ActivityId` | `rex::ActivityId` (section 10) |
| `SharedRef<T>`, any class `T` (an `IOSurface`, a `CAMetalLayer`, your own) | `SharedRef<T>`, any class `T` (a `Surface`, a `Bitmap`, your own) | `rex::SharedRef` (section 11) |

Notes:

- Rust keeps each platform's exact width: Swift `Int` and Kotlin `Long` are both `i64`.
- Unsigned integers on Android: Kotlin's `UByte`, `UShort`, `UInt` and `ULong` don't cross (they are value classes),
  and a `@Rex` member that takes or returns one, in a list, map or lambda too, is a compile error that names the
  signed type to take instead (`REX_UNSIGNED_INTEGER`). Where Rust needs the value unsigned, declare the record or
  union in Rust (sections 4 and 12) with `u8`, `u16` or `u32` fields: the generated Kotlin
  holds a `u8` or `u16` in an `Int` and a `u32` in a `Long`, which hold every value, with the range in the field's
  KDoc, and Rust's codec refuses a value outside it from Kotlin or JavaScript with `ERR_REX_DECODE` ("256 is out
  of range for a Rust u8"). A `u64` field has no Kotlin form and is an error at generation: use `i64`, or a
  `String` past `i64::MAX`.
- A Kotlin record field with a default crosses with a presence byte, so Rust sees it as `Option<T>`.
- A union crosses as an `i32` case index, then the case's values. On Apple, mark the enum `@RexUnion`. A case is a
  tag (`case empty`), carries one value (`case circle(radius: Double)`), or carries two or more labeled values
  (`case segment(from: Point, to: Point)`), which cross as the fields of a record named after the case (`Segment`),
  as a Kotlin `data class` variant carries its record. Rust gets one variant per case, named in PascalCase. A Swift
  and a Kotlin union of the same name generate one Rust enum when their cases and values agree (Swift's case `at`
  and Kotlin's class `At` are one member); otherwise generation fails naming both. A case can't carry a closure
  or unlabeled values (`case pair(Int, Int)`), and the union can't be generic.
- With expo-modules-core, a `@RexUnion` whose every case carries one value is also Expo's `@Union`, so JavaScript
  can pass it. JavaScript can't pass any other `@RexUnion` yet (`ERR_REX_NOT_IN_JAVASCRIPT`), nor can Bun and Node
  (`ERR_REX_NOT_ON_NODE`); Rust can.
- A union's case may hold another union (`case answered(Consent)`, Kotlin `value class Answered(val value:
  Consent)`), and a record's field may be a union, optional or in a list, on every backend. Rust's enum holds the
  inner enum (`Change::Answered(Consent::Later(5))`). On Android the outer union must then be a `@RexUnion`:
  JavaScript can't pick a case inside a case, so an `@Union` holding another union is a compile error that says so.
  A record holding a union may be in either.
- On Android, `@Union` follows JavaScript's rules: every case must be one JavaScript can pick (no case an earlier
  one takes every value of) and no case's single value may be nullable. A union only Kotlin and Rust pass is
  `@RexUnion` (`dev.improve.rex.RexUnion`) instead: the same sealed interface, codec and case order, without those
  rules. JavaScript can't pass one, so a member or event JavaScript sees can't use it, even inside a record, list or
  lambda: that is a compile error (`REX_UNION_IN_JAVASCRIPT`). Mark such a `@Rex` member or `@Event` `@RS`
  (`dev.improve.rex.RS`): Rust binds it as before, and JavaScript's registry and TypeScript leave it out.

  ```kotlin
  @RexUnion
  sealed interface Change {
    @Record data class Opened(val id: Int, val title: String) : Change
    @Record data class Launched(val id: Int, val title: String) : Change   // the same fields: fine
    @JvmInline value class Placed(val at: Double?) : Change                // a nullable value: fine
    data object Closed : Change
  }

  @Event @RS val onChange = event<Change>()
  @Rex @RS fun apply(change: Change, then: (Change) -> Unit) { ... }
  ```
- Expo's codec does not accept `ShortArray` or `CharArray`, so Rex doesn't either.
- `ByteArray`, primitive arrays, `RexBuffer` and `SharedRef` ride their own JNI slot on Android, with no size limit. Other values
  use the thread's 256 KiB buffer, and larger ones Expo's overflow route.

## 5. Async members and errors

Swift `async` (and `async throws`) members, and on Android the `suspend` members a declaration's `async fn` generates,
are async calls from Rust:

```rust
async fn pick(&self, delay_ms: i64) -> String;   // in the #[rex::module] trait
```

```swift
public func pick(delayMs: Int) async throws -> String {
  try await Task.sleep(for: .milliseconds(delayMs))
  guard let value = text.withLock({ $0 }) else {
    throw Exception(name: "NothingToPick", description: "Nothing to pick", code: "ERR_NOTHING_TO_PICK")
  }
  return value
}
```

```kotlin
class NothingToPick : JavaScriptThrowable("Nothing to pick") {
  override val code = "ERR_NOTHING_TO_PICK"
}

// The Spec has `abstract suspend fun pick(delayMs: Long): String`, from `async fn pick(&self, delay_ms: i64) -> String`.
override suspend fun pick(delayMs: Long): String {
  delay(delayMs)
  return text ?: throw NothingToPick()
}
```

In Rust the method returns `rex::AsyncCall<String>`, a future that started when the method was called. Await it on
any executor, or use `rex::block_on`. Dropping it before it completes cancels the Swift task or the Kotlin coroutine.

Every call, sync or async, returns `rex::Result`. A `rex::Error` carries the code JavaScript would see (a Swift
`CodedError`'s or `Exception`'s code, a Kotlin `JavaScriptThrowable`'s code, otherwise the error's type name), the
message, and a `kind`: `Thrown`, `Cancelled`, `Decode`, `Drift`, `ClosureDropped`, `Panic` or `ActivityGone`. Its
`Display` is `CODE: message`.

Match on codes you chose. A Kotlin exception with no code reaches Rust under its class name
(`java.lang.IllegalStateException`), and R8 renames an app's own classes in a release build: give every error Rust
matches a code, with a `JavaScriptThrowable` subclass as above or `RexCallException(code, message)`. A Rust closure
that fails (`Closure::try_new_in`) throws its `rex::Error`'s code into Kotlin the same way.

## 6. Events and their hooks

```rust
#[rex(event, observed)]
fn changed(payload: ClipItem);   // in the #[rex::module] trait
```

```swift
@RexModule
public final class Clipboard: ClipboardSpec {
  public func changedObserved() { /* start watching */ }
  public func changedUnobserved() { /* stop watching */ }

  public func write(text value: String) {
    text.withLock { $0 = value }
    changed(ClipItem(text: value, tags: [], score: nil))   // the emit function the Spec gives the class
  }
}
```

On Apple the Spec gives the class one emit function per event, named after it, and, for an `observed` event, the
hooks `<event>Observed()` and `<event>Unobserved()`, which do nothing until the class implements them.

On Android the event is declared in Rust (`#[rex(event, observed)] fn changed(payload: ClipItem);`) and lives in the
Spec, `val onChanged = event<ClipItem>(onStartObserving = ::onChangedObserved, onStopObserving = ::onChangedUnobserved)`
with two `protected open` hooks; the implementation overrides the hooks it needs and emits:

```kotlin
override fun onChangedObserved() { /* start watching */ }

override fun onChangedUnobserved() { /* stop watching */ }

override fun write(text: String) {
  this.text = text
  onChanged.emit(ClipItem(text, emptyList(), null))
}
```

The event's name drops a leading `on` (`onChanged` and `changed` are both `changed`), and Rust's method is
`on_<name>`:

```rust
let subscription = clipboard.on_changed(|item: rex::Result<ClipItem>| match item {
    Ok(item) => println!("{}", item.text),
    Err(error) => eprintln!("{error}"),
})?;
drop(subscription); // removes the handler; no call starts after this
```

- One emit reaches every Rust and every JavaScript listener once. Rust's handler runs on the emitting thread.
- The start and stop hooks follow one listener count shared by Rust and JavaScript: start on its first listener,
  stop when the last leaves, whatever the order.
- A payload that fails to decode reaches the handler as an `Err`.
- `#[rex(rs)]` (`@RS` in the Spec) keeps an event from JavaScript: only Rust hears it (section 4, unions). JavaScript's
  `addListener` for it throws at once, saying the event is `@RS`, rather than adding a listener that never fires.

To hear several events of a module, implement its `<Module>Events` trait, which has one method per event that does
nothing until implemented, and subscribe it once with `subscribe_all`. The one subscription removes them all when
dropped:

```rust
struct Watcher;

impl ClipboardEvents for Watcher {
    fn changed(&self, item: ClipItem) {
        println!("{}", item.text);
    }
    // `cleared` and the rest keep their defaults, which do nothing.
    fn failed(&self, event: &'static str, error: rex::Error) {
        eprintln!("{event}: {error}");
    }
}

let subscription = Clipboard::get().subscribe_all(Watcher)?;
```

- A method takes the payload itself (none for a `Unit` payload); a payload that fails to decode goes to `failed`
  with the event's name instead.
- The trait has the events every platform of the module declares, so the same code subscribes on each. It works on
  mocks too (section 13).
- Where a generated type is already named `<Module>Events`, the trait is `<Module>EventHandlers`; where an event is
  named `failed`, the error method is `event_failed`; where a member is named `subscribe_all`, the method is
  `subscribe_all_events`.

### Names a member can't take

Every module's generated Rust API has `get`, `try_get`, `bind`, `bind_as`, `raw` and `mock`, on every backend (some
exist on one backend only, but the names are reserved on all). A `@Rex` member whose Rust name is one of them
(`bind`, or `tryGet`) fails generation, on Android, Apple and under mocks alike, with a message that names the word:

```text
Device: member `bind` would be `Device::bind` in Rust, which every module's generated API has (`bind(host)`, Android's
binding to a host). Rename the member: these names are reserved on every backend and under mocks: get, try_get, bind,
bind_as, raw, mock
```

Two generated methods may not share a name either: a member and a property of one JavaScript name, a member named
`setCount` beside a settable property `count`, a member `onChange` beside an event `change`, or a member `peekNow`
beside a synchronous `@MainActor` member `peek` (Apple's in-place form). The message names both. `subscribe_all` and
the mock's `emit_<event>` give way to a member of that name (`subscribe_all_events`, `emit_<event>_event`), and fail
only when that name is taken too. A member may share a name with a method of `<Module>Events`, which is another type.

## 7. Closures

A member may take a closure parameter. JavaScript passes a function, as in Expo; Rust passes a Rust closure;
Kotlin and Swift code may pass a lambda. On Android the declaration's `&rex::Closure<(A, …), R>` is a generated
`fun interface` in the Spec's `Callbacks.kt` (one per signature, `suspend` for an `AsyncClosure`), called as a
function. Its name includes the argument and result types and a signature fingerprint, so moving or adding
a member leaves it usable in Kotlin implementations. Swift sees an inline closure type.

Keep data in a record and pass its callback separately, as in
`fn start(&self, config: &Config, end: &rex::Closure<(), ()>);`. The separate parameter preserves the
callback's borrow, revocation and detach rules. A closure in a record is rejected with `REX0206`.

```rust
fn map(&self, items: &[String], transform: &rex::Closure<(String,), String>) -> Vec<String>;
async fn map_async(&self, text: &str, transform: &rex::AsyncClosure<(String,), String>) -> String;
```

```swift
public func map(items: [String], transform: @escaping @Sendable (String) throws -> String) throws -> [String] {
  try items.map(transform)
}

public func mapAsync(text: String, transform: @escaping @Sendable (String) async throws -> String) async throws -> String {
  try await transform(text)
}
```

```kotlin
// fn apply(&self, value: i32, f: &rex::Closure<(i32,), i32>) -> i32;
override fun apply(value: Int, f: RexCallback_Int_To_Int_8480b96b47989035): Int = f(value)

// async fn await_closure(&self, f: &rex::AsyncClosure<(i32,), i32>, x: i32) -> i32;
override suspend fun awaitClosure(f: RexAsyncCallback_Int_To_Int_b037e30b585815f1, x: Int): Int = f(x)
```

```rust
let upper = rex::Closure::new(|text: String| text.to_uppercase());
let mapped = callbacks.map(&["a".to_string(), "b".to_string()], &upper)?;

let checked = rex::Closure::try_new(|text: String| -> rex::Result<String> {
    if text.is_empty() { Err(rex::Error::new("ERR_EMPTY", "empty")) } else { Ok(text) }
});

let later = rex::AsyncClosure::new(|text: String| async move { Ok(format!("{text}!")) });
let result = rex::block_on(callbacks.map_async("hi", &later))?;
```

- The closure runs inline on the thread that calls it. Re-entering the module from inside it works.
- **Re-entrancy.** A closure may call back into the module, and that member may call the same closure again on the
  same thread, any number of levels deep: Kotlin calls a key handler on the main thread, the handler calls a `@Rex`
  member, the member calls the handler again, and every level returns its own value. Rex holds no lock across a
  closure call and no closure is borrowed while it runs, for lambdas and primitive `fun interface`s alike, on
  Android, Apple and under mocks. What you may not do is hold a lock of your own across the call: a module (or a
  mock) that calls a stored handler while holding the mutex that guards it deadlocks when the handler re-enters a
  member that takes it. Copy the handler out, release the lock, then call. In Rust,
  `slot.lock().unwrap().clone().unwrap().call(..)` keeps the guard alive to the end of the statement: take the handler
  in a `let` of its own first. Tests: `ReentrancyTest` (JVM and ART), `MainThreadReentrancyTest` (the device's main
  thread), `rex-android-mocks/tests/reentrancy.rs`.
- Dropping the Rust `Closure` revokes it: a later call fails with `ERR_REX_CLOSURE_DROPPED` and never crashes. A
  panic becomes `ERR_REX_PANIC`.
- On Android, `Closure::new` uses the current host (`new_in(&host, …)` takes one explicitly), and `detach()` hands
  ownership to Kotlin: the Rust box is dropped when the collector frees the last lambda. On Apple, and in mocks,
  `detach()` leaves it unrevoked to whoever holds it (Swift, or a mock's `HeldClosure`, section 13), so code
  that hands a module a closure for good compiles and runs the same on a Mac against its mock.
- On Apple, an async closure's future runs on a spawner (`rex::apple::set_spawner`; the default is a thread per
  call). On Android it is polled once inline and then by whichever thread wakes it.
- In a Swift Spec a closure parameter is `@escaping @Sendable` and `throws`. Optional closures, closures inside other
  types, and returned closures are errors in the Rust declaration.
- **Arity.** A closure takes at most 8 arguments (`rex::MAX_CLOSURE_ARGUMENTS`), and a member at most 8 (Expo's
  `Trampoline.MAX_ARGUMENTS` on Android; REX0107 in the declaration). Past that, pass a record that holds the values.
  Each limit is an error when the declaration is read, never a runtime one, and it says to pass a record.
- **Closures called every frame.** On Android, a closure whose types are all `i32`, `i64`, `f32`, `f64` and `bool`
  (returning one of those or nothing) is called with its values in 64-bit slots: nothing is boxed and nothing is
  allocated, for every such generated interface (`PrimitiveClosureAllocationTest`, `ArtBenchmarkTest`). On an
  emulator a call costs 12 ns and 0 bytes, against 9 ns for a bare `external fun`. A closure with a record or a
  string still boxes and crosses through the buffer (16 bytes and 138 ns for `(KeyEvent) -> Boolean`) until REX.md's
  stage S7.

  On Apple there is nothing to declare: a sync closure parameter whose types are all `Bool`, `Int32`, `Int`, `Int64`,
  `Float` and `Double` (or that returns nothing) is called that way already, with its values in 64-bit slots on the
  stack (`RexRustFunction.callSlots`), where any other closure encodes its arguments and result (3 allocations a call).

### Installed closures (`#[rex(installed)]`)

When Rust installs long-lived callbacks into a Kotlin or Swift module during startup, declare them with
`#[rex(installed)]` instead of writing `lateinit var` fields and `bind*` methods by hand:

```rust
#[rex::module(kotlin = "dev.improve.frame.FrameModule", swift = "FrameModule")]
pub trait Frame {
    #[rex(installed)]
    fn profiles(create: rex::Closure<(ProfileOptions,), bool>, release: rex::Closure<(i64,), ()>);

    #[rex(installed)]
    fn decider(run: rex::Closure<(i32,), i32>);
}
```

- **The Spec owns the storage.** The implementing class writes no field and no `bind*` override.
  - A single-closure member exposes the closure directly: `val decider: RexCallback_…` in Kotlin,
    `var decider: @Sendable (Int32) throws -> Int32 { get throws }` in Swift.
  - A group of 2–8 closures generates a holder in the Spec file: `class FrameProfiles(val create: …, val release: …)`
    in Kotlin, `public struct FrameProfiles: Sendable` in Swift.
- **Reading before install.** Reading `profiles` or `decider` before Rust installs it throws
  `ERR_REX_NOT_INSTALLED` naming the module and member (`RexNotInstalledException` in Kotlin,
  `RexNotInstalledError` in Swift). Use `profilesOrNull` / `deciderOrNull` when absence is expected.
- **Installing from Rust.** Rust calls `install_<name>` with owned closures:

  ```rust
  frame.install_profiles(
      rex::Closure::new(|opts: ProfileOptions| create_profile(opts)),
      rex::Closure::new(|id: i64| release_profile(id)),
  )?;
  ```

  `install_<name>` detaches each closure on `Ok(())` so you do not call `.detach()` by hand. Calling it again
  replaces the stored closures (the previous closures are dropped immediately on Apple and reclaimed by GC on
  Android).
- **Use in Kotlin and Swift:**

  ```kotlin
  // Implementing class: no field, no override fun bindProfiles(...)
  val ok = profiles.create(options)
  profilesOrNull?.release(id)
  val next = decider(42)
  ```

  ```swift
  // Implementing class: no stored property, no func bindProfiles(...)
  let ok = try profiles.create(options)
  try profilesOrNull?.release(id)
  let next = try decider(42)
  ```

- **Cost.** Installed closures use the exact same `fun interface` / slot-call path as stored closures: zero
  allocations per call on both JVM/ART and Apple. For hot loops in Swift, bind `let f = try decider` once outside
  the loop to avoid repeating the lock read per iteration.
- **Mocks.** `<Module>Mock` provides `fn install_<name>(&self, c: &rex::Closure<…>, …) -> rex::Result<()>`. Store
  `c.hold()` in the mock; `install_<name>` detaches the closures when the mock returns `Ok(())`.
- **Node and Web.** `#[rex(installed)]` is implicitly Rust-only (`rs`) and omitted from JavaScript and TypeScript.
  The Node host still verifies its vtable fingerprint from `generated/rex.json`. Web does not support installed
  closures: calling `install_<name>` on web returns `ERR_REX_UNSUPPORTED_PLATFORM`, and `web/<Module>Spec.ts`
  omits them.

## 8. Main-actor members (Apple)

A member declared `#[rex(main_actor)]` is `@MainActor` in the Spec, and the class implements it on the main actor.
A property cannot be.

```rust
#[rex(main_actor)]
async fn set_title(&self, title: &str) -> String;
#[rex(main_actor)]
fn peek_title(&self) -> String;
```

```swift
@MainActor private var title = "untitled"

@MainActor public func setTitle(title: String) async -> String {
  let old = self.title
  self.title = title
  return old
}

@MainActor public func peekTitle() -> String { title }
```

- **Async**: the task starts on the main actor directly, with no job on the global executor first. On macOS 26 and
  iOS 26 and later it uses `Task.immediate`, so a caller already on the main thread (Bun and Node call from it) runs
  the body in place until it first suspends; before 26 it is one job on the main queue (`Task { @MainActor in }`).
- **Sync**: it runs in place when the caller is on the main thread. Called from any other thread it fails with
  `ERR_REX_NOT_MAIN_THREAD`, naming `Module.member` (`'Clipboard.peekTitle' is @MainActor and synchronous…`). It never
  blocks waiting for the main thread, which would deadlock a caller that is the main thread.

Rust gets two methods for a sync `@MainActor` member:

```rust
let title: rex::AsyncCall<String> = clipboard.peek_title(); // dispatched on the main queue; works from any thread
let title: rex::Result<String> = clipboard.peek_title_now(); // in place; only on the main thread
```

`peek_title()` completes only while the main thread drains its queue (a run loop, or the app's main loop): don't
block the main thread waiting for it. Dropping it does not stop a call already queued. Async `@MainActor` members are
plain `AsyncCall`s.

Expo's rule for `@JS` members is unchanged: Expo requires a `@MainActor` module function to be async. Under Expo,
JavaScript calls a sync `main_actor` member from its own thread, so it gets a promise that settles after the hop
to the main actor, as for an async `@MainActor` function.

## 9. RexBuffer

A `RexBuffer` is memory that Swift or Kotlin and Rust share with no copy: a fixed-size, zeroed, aligned region with
a reference held by each side. A `@Rex` member takes or returns one; from then on both sides read and write it
through views generated from one layout declared in Rust.

```rust
rex::rex_buffer::layout! {
    /// A pose: position, then rotation.
    pub struct Pose(PoseView) = 28 {
        tx: f32 = 0, ty: f32 = 4, tz: f32 = 8,
        qx: f32 = 12, qy: f32 = 16, qz: f32 = 20, qw: f32 = 24,
    }

    pub struct Frame(FrameView) = 64 {
        seq: u32 = 0 sync,
        input: Pose = 4,
        result: Pose = 32 out,
    }
}
```

- Offsets are explicit. The macro checks at compile time that every field is aligned to its width, inside the
  layout, and overlaps no other field. Kinds: `u8 i8 u16 i16 u32 i32 u64 i64 f32 f64 bool`, a nested layout, or an
  array `[T; N]`.
- `out`: only Rust writes the field (no Kotlin or Swift setter). `sync`: a `u32`/`i32`/`u64`/`i64` word written with
  Release and read with Acquire, for handing over without a call.
- Generate the Kotlin and Swift views from the same declaration with `rex_buffer::codegen::kotlin(package, roots)`
  and `rex_buffer::codegen::swift(roots)`, written with `rex_buffer::codegen::sync_file(path, text, check)` and
  checked in.

```swift
public func frame() -> RexBuffer { buffer }     // `fn frame(&self) -> rex::RexBuffer;` in the trait
let view = try FrameView(buffer)                  // generated
view.seq = 1
```

```rust
let buffer: rex::RexBuffer = module.frame()?;     // or rex::RexBuffer::allocate(len)?
use rex::rex_buffer::RegionExt;
let frame = buffer.view::<Frame>()?;              // checks open, size, alignment and layout once
let x = frame.input().tx().get();
frame.result().tx().set(x);
```

Rules:

- **Lifetime.** Either side may drop its reference at any time; the memory is freed when the last reference goes.
  `close()` retires a buffer for new views and calls (`ERR_REX_BUFFER_CLOSED`); existing views keep working.
- **Android absence.** Use `&rex::RexBuffer` for an argument and `rex::RexBuffer` for a result (`REX0209`).
  An empty buffer can stand for absence when the API reserves it. Offer a separate member without the buffer
  argument if emptiness has meaning, or store a presence flag in the returned buffer.
- **Where.** A `RexBuffer` is a member's parameter or result, on its own; an `async`/`suspend` member
  may return one too (`suspend fun frameLater(): RexBuffer`, `func frameLater() async -> RexBuffer`), and Rust gets
  it as an `AsyncCall<RexBuffer>`. Rex takes Rust's reference as the call completes, so a call that completes and is
  dropped unawaited frees nothing early and leaks nothing. Not inside a record, list or map, a closure or a Kotlin
  `Promise` result: to hand one over later, use `suspend`.
- **Drift.** The first view records the layout's canonical text in the buffer; a later view with another layout
  fails with `ERR_REX_LAYOUT_DRIFT`, naming the field.
- **A view per call is cheap.** Keep a view while you use the buffer when you can, but making one each frame is fine:
  on Android the buffer remembers the last Rust layout checked against it, so a second `view::<L>()` reads two
  fields instead of sending the layout's text to Kotlin (6.6 µs and 584 bytes a view before, 40 ns and none now, on an
  emulator). A `RexBuffer` result costs one owning reference: about 170 ns on an emulator against 55 ns for a raw
  JNI call that returns a `ByteBuffer` and keeps nothing.
- **Consistency.** Each field access is one atomic access of its width. Consistency across fields comes from a
  phase handover: the call that exists anyway (one side writes, then calls or returns; the other reads after), or a
  `sync` word.
- **Snapshots.** Every generated view also has `snapshot()`: `load()` copies the record into an array, and
  `commit()` copies back the fields this side writes. With checks on (debug builds), `commit()` fails with
  `ERR_REX_PHASE` naming the field on a lost update or a write to an `out` field. On Android, use a snapshot when a
  frame reads 16 or more fields of one record, or writes 48 or more; below that, the view's own accessors are faster.
  On Apple, use the views at every size; a snapshot is there only for a consistent copy.
- **JavaScript.** On Apple, with expo-modules-core, a `RexBuffer` is an `ArrayBuffer` over the same memory. On
  Android it is an opaque Expo shared object: JavaScript can hold it and pass it back, but not read the bytes.
- The Node half does not pass `RexBuffer`s yet: such a member throws `ERR_REX_NOT_ON_NODE` there.

## 10. Per-activity state (Android)

A Rex module is one app-wide instance that Rust and every React host call. State per Android activity uses
`perActivity`:

```kotlin
@RexModule
class WindowsModule : WindowsSpec() {   // fn activities(&self) -> Vec<rex::ActivityId>; fn title(&self, activity: rex::ActivityId) -> String;
  private val windows = perActivity { _, activity -> WindowState(activity) }

  override fun activities(): List<ActivityId> = windows.ids

  override fun title(activity: ActivityId): String = windows[activity].title
}
```

- `create` runs on the main thread when an activity is created, and for every activity already alive when the state
  is made. `windows[id]` throws `ActivityGoneException` (`ERR_ACTIVITY_GONE`) once the activity is destroyed.
- An activity is known from the start of its own `onCreate` (Android 10 and later, from `onActivityPreCreated`): code
  ahead of `super.onCreate` already gets `RexActivities.activityId(this)` and `windows[this]`, since `create` has
  run, and the activity is `currentActivity` if none was in front. Each activity is created once: `onActivityCreated`
  and `RexActivities.adopt` do nothing for one Rex tracks. Before Android 10 Rex hears of it inside `super.onCreate`.
- Inside the activity, look its state up by the activity itself: `windows[this]` (or `windows.getOrNull(this)`), and
  `RexActivities.activityId(this)` for the `ActivityId` to hand Rust. `windows[activity]` throws
  `IllegalStateException` for an activity Rex does not track: destroyed, or created before Rex started and never
  adopted.
- Rust sees `ActivityId` as `rex::ActivityId` (also `rex::android::ActivityId`), which exists on every host, passed
  by value, and a call for a destroyed activity as `Err` with `kind() == ErrorKind::ActivityGone`.
- A member that needs the activity in front, rather than one named by id, calls `requireCurrentActivity()`: it throws
  `NoActivityException` (`ERR_NO_ACTIVITY`) when there is none, for example in a process that runs only a service.
- Rust can follow the same lifecycle with no module in between, with one shape on every backend, so the code needs
  no `cfg`:

```rust
let _activities: rex::Subscription = rex::on_activity(|change| match change {
    rex::ActivityChange::Created(id) => println!("created {}", id.0),
    rex::ActivityChange::Destroyed(id) => println!("destroyed {}", id.0),
})?;
```

The activities alive now are reported `Created` first, before `on_activity` returns; dropping the subscription
unsubscribes. If Rex is started after an activity exists, call `RexActivities.adopt(activity)` for it. On the Apple
backend, which has no activities, and under mocks, the listener hears the activities a test reports:

```rust
let _guard = rex::mock::exclusive(); // or a module's mock(): any guard
rex::mock::activity(rex::ActivityChange::Created(rex::ActivityId(1)))?;   // the code under test hears it
rex::mock::activity(rex::ActivityChange::Destroyed(rex::ActivityId(1)))?;
```

`rex::mock::activity` reports on the calling thread, which must hold the guard, and refuses
(`ERR_REX_MOCK_ACTIVITY`) a `Created` of an activity alive or a `Destroyed` of one that isn't, which Android never
sends. When the guard drops, the activities created and the listeners subscribed since are gone.

## 11. Platform objects (`SharedRef<T>`)

A platform object (an Android `Surface`, a `Bitmap`, a `HardwareBuffer`, or a class of your own) crosses as Expo's
`SharedRef<T>`. Rust gets a reference to the object the `SharedRef` carries, and does with it what JNI or the NDK
allows. Rex knows nothing about the object's type.

The declaration names the class (`#[rex(kotlin = "android.view.Surface")]` on the parameter, result, property or
payload), and the Spec carries it, `SharedRef<Any>` where none is named:

```kotlin
override fun attach(target: SharedRef<Surface>?) { … }             // Rust hands Kotlin an object, or null
override fun output(): SharedRef<Surface> = RexSharedRef(surface)   // Kotlin hands Rust one
override fun onTarget(handler: SurfacesOnTargetHandler) { … }       // a closure's argument or result
onFrame.emit(RexSharedRef(buffer))                                   // an event payload, `event<SharedRef<HardwareBuffer>>()` in the Spec
```

```rust
let surface: rex::SharedRef = module.output()?;
let env = rex::android::env()?; // the calling thread's JNIEnv, attached if it was not
let window = unsafe { ANativeWindow_fromSurface(env as _, surface.as_raw() as _) };

let back = unsafe { rex::SharedRef::from_local(ANativeWindow_toSurface(env as _, window) as _) }?;
module.attach(Some(&back))?; // Kotlin gets a RexSharedRef carrying that Surface
```

- **Declare `SharedRef<T>` itself**, nullable or not, never a subclass: Rex makes a `RexSharedRef` when Rust hands an
  object over. Return any `SharedRef` from Kotlin; `RexSharedRef(value)` is the plain one.
- **Where.** A member's parameter, a member's result (a `suspend` one too), a property, an event payload, and a
  parameter or result of a non-suspend closure. Not inside a record, list or map, not in a `Promise` result, and not
  in a suspend or `Promise` closure: those positions stay `@JS` only, and the compiler says so (to return one later,
  declare the member `suspend`). A suspend member's result is lent until Rust has decoded it, which Rex does as the
  call completes, so a call nobody awaits leaks nothing.
- **Ownership.** A `rex::SharedRef` owns one JNI global reference to the object: the object lives while it does,
  `Clone` takes another, `Drop` deletes it, on any thread. A closure argument or event payload is lent for the call:
  Rex took its own reference for you, so keep the `rex::SharedRef` as long as you like.
- **Using it.** `as_raw()` is the `jobject`, valid on every thread while the `SharedRef` lives; use it with
  `rex::android::env()`. `SharedRef::from_raw` takes a reference to a local or global reference you have;
  `from_local` also deletes the local one, which a thread with no Java frame must do.
- **The wrong class.** An object that is not a `T` for a `SharedRef<T>` parameter fails the call with
  `java.lang.IllegalArgumentException` before the member runs.
- **JavaScript.** The same members work from JavaScript, where a `RexSharedRef` is Expo's `SharedRef`.

On Apple the Rust declaration names the Swift class of each `rex::SharedRef` with `#[rex(swift = "...")]`, on the
member for its result or on the parameter; the Spec then has `SharedRef<T>` there (Expo's `SharedRef`, or without
Expo the one RexCore declares, with the same `ref` and `init(_:)`). An unnamed one is `SharedRef<AnyObject>`:

```rust
fn attach(&self, #[rex(swift = "CAMetalLayer")] target: Option<&rex::SharedRef>);   // Rust lends Swift an object
#[rex(swift = "CAMetalLayer")]
fn output(&self) -> rex::SharedRef;                                                  // Swift gives Rust one
fn on_target(&self, #[rex(swift = "CAMetalLayer")] handler: &rex::Closure<(rex::SharedRef,), ()>);
```

```swift
public func attach(target: SharedRef<CAMetalLayer>?) { … }
public func output() -> SharedRef<CAMetalLayer> { SharedRef(layer) }
public func onTarget(handler: @escaping @Sendable (SharedRef<CAMetalLayer>) throws -> Void) { … }
```

```rust
let layer: rex::SharedRef = module.output()?; // Rust owns one retain of the CAMetalLayer
let pointer = layer.as_ptr();                 // the `id`, valid while `layer` lives, on any thread
module.attach(Some(&layer))?;                 // lent for the call: Swift retains what it keeps
```

- **Ownership.** A `rex::SharedRef` owns one retain: the object lives while it does, `Clone` retains, `Drop`
  releases, on any thread. What Swift returns, Rust owns; what Rust passes, Swift retains if it keeps it. Make one
  from a pointer you have with `SharedRef::from_raw` (retains) or `from_retained` (adopts a +1 reference).
- **Where.** As on Android (an `async` closure stands for a suspend one). An `async` member, an async property and a
  `@MainActor` member may return one: Rust adopts the retain Swift gives as the call completes, awaited or not.
- **The wrong class.** An object that is not a `T` fails the call with code `ERR_ARGUMENT_CAST` before the member runs.
  Swift checks the class with `as?`, which can't tell Core Foundation types apart.
- **With Expo**, `SharedRef` isn't `Sendable` (Expo's `@SharedObject` makes each subclass `@unchecked Sendable`
  instead), and Expo's own JavaScript half sends an event's payload, and an async or `@MainActor` member's arguments,
  across isolation, so those positions don't compile with a plain `SharedRef<T>`. If your objects are safe to share,
  declare it in the module, under `#if canImport(ExpoModulesCore)`:
  `extension SharedRef: @retroactive @unchecked Sendable {}`. Rex's own half needs no `Sendable`.
- **Bun and Node** can't pass one yet: such a member throws `ERR_REX_NOT_ON_NODE`, and such an event doesn't reach
  JavaScript there.
- **Mocks.** With the `mock` feature, a test makes the objects itself (any Objective-C or Core Foundation object); no
  Swift is linked.

## 12. Generating the platform code

### Constants

```rust
#[rex::constant(typescript, kotlin, swift)]
pub const LICENSES: &[&str] = &["MIT", "Apache-2.0"];
```

Import `LICENSES` from `generated/typescript/constants.gen.ts` in a browser, test or server. Kotlin and Swift
read the same value from `<Crate>Constants.LICENSES`. Omit a language from the attribute if it does not need
the value. Doc comments follow the constant into the generated file.

Use literals, arrays, named Rex record literals, references to crate constants or numeric expressions
with arithmetic, shifts, parentheses, unary minus and casts. Regenerate after editing a constant or one of
its inputs. `rex-codegen check` reports stale values.

### Running the generator

The Rust declaration is the only source. Rust's caller API is `#[rex::module]`'s expansion of it, in place, with
nothing checked in; Kotlin, Swift and TypeScript are written by `rex-codegen` into the crate's `generated/` folder,
which is committed. [REX.md](../REX.md) section 6 says what each file holds and section 7 how the generator runs.

```sh
cd rust
cargo run -p rexc-codegen --bin rex-codegen -- generate --manifest-path <crate>/Cargo.toml
cargo run -p rexc-codegen --bin rex-codegen -- check --manifest-path <crate>/Cargo.toml   # in CI
cargo run -p rexc-codegen --bin rex-codegen -- explain <code>                             # e.g. REX0401
```

- `generate` writes `generated/` (Specs, `Types.kt`/`<Crate>Types.swift`, `Callbacks.kt`, the registration lists
  `<Crate>Modules.kt`/`.swift`, TypeScript and `rex.json`) and removes generated files that no declaration writes any
  more when the generated header names the current crate. Crates can share an output directory. If they
  need the same file, Rex reports `REX0404` with both crates before writing. `check` writes nothing and fails naming each stale file and the declarations that changed it, so CI catches a
  declaration that changed without regenerating. Every file is byte-for-byte reproducible.
- Rex follows Rust's module paths, including `#[path]`, and skips `#[cfg(test)]` modules.
- `kotlin-dir`, `swift-dir`, `typescript-dir` and `kotlin-package` in `[package.metadata.rex]` of the crate's
  `Cargo.toml` move the output where a build system needs it (REX.md 6.2). The defaults follow Nitro Modules'
  `<platform>/<language>` layout: `generated/android/kotlin/<package path>/`, `generated/ios/swift/`,
  `generated/typescript/`. A configured native directory without a `generated` component gets a `generated/`
  subdirectory, unless `kotlin-file` / `swift-file` mark the files by name (`"-{name}.kt"`, `"-{name}.swift"`): then
  they are written into the directory itself, beside hand-written code, as `typescript-dir = "."` does with
  `typescript-file = "-{name}.ts"`. TypeScript files are named `<Module>.gen.ts` and `types.gen.ts` unless
  `typescript-file` says otherwise.
- A type behind `#[cfg(...)]` is ignored until a module member or event reaches it, directly or through
  another type. If it does, make the type unconditional (`REX0105`).
- **Types.** Records, enums and unions declared in Rust (`#[derive(rex::Record)]`, `rex::Enum`, `rex::Union`) are the
  source for every language. Kotlin and Swift emit the types their members or events reach, including through
  nested types and closures. A types-only crate exports its types through `kotlin-package` or `swift-dir`. Field types are those of section 4, and anything else (`usize`, a generic, a type from
  a crate that is not a Rex crate) is an error naming the field. A field `weight_kg` is `weightKg` in Kotlin and Swift;
  an enum crosses by its camel-cased case name (Kotlin `OPEN_CONNECTION("openConnection")`). A union variant with
  two or more fields carries them as a record named after the variant, so no other type may have that name.
- **Kotlin.** A record is an `@Record` data class, an enum an `Enumerable` enum, and a union an `@Union` sealed
  interface (a `@Tag` object, a value class, or an `@Record` class named after the case). A `u8` or `u16` field is a
  Kotlin `Int` and a `u32` a `Long` (section 4); a `u64`, `rex::Url` or `rex::Date` has no Kotlin form and is an error
  naming the field. A union JavaScript can't tell the cases of apart (a case whose single value is optional, or one an
  earlier case takes every value of) is a `@RexUnion` instead, with a comment saying why: the members and events that
  use it must be `#[rex(rs)]` (section 4), or the cases changed so that JavaScript tells them apart.
- **Doc comments** (`///`) on the declarations, their members, fields and cases become KDoc, Swift `///` comments and
  TSDoc.
- **Types another crate owns.** A crate uses another Rex crate's types through a path dependency in its `Cargo.toml`
  (the owner depends on `rexc`, which makes it a Rex crate: the generator reads no other path dependency);
  the generator reads the owner's declarations, and the user writes no Kotlin or Swift for them: the owner's
  `generated/` holds one class per type, however many crates use it. In Gradle, the using module's project depends on
  the project that compiles the owner's `generated/android/kotlin`.

What `#[rex::module]` expands to, per module (REX.md 6.1):

- a struct with the trait's name, with `get()` and `try_get()` (and on Android `bind`, `bind_as` and `raw`);
- one method per member: `rex::Result<T>` for sync members, `rex::AsyncCall<T>` for async ones;
- a getter `x()` per property, and `set_x(value)` where the declaration has a setter;
- `on_<event>(handler) -> rex::Result<rex::Subscription>` per event;
- `<Module>Events` and `subscribe_all(events) -> rex::Result<rex::Subscription>`, when the module has events (section 6);
- `<Module>Mock`, `<Module>::mock` and `emit_<event>` for mocks (see "Tests without Swift or Kotlin").

## 13. Calling from Rust

```rust
let clipboard = Clipboard::try_get()?;   // rex::Bound<Clipboard>
clipboard.write("hello")?;
let item = clipboard.round_trip(&ClipItem { text: "x".into(), tags: vec![], score: None })?;
```

`get()` is `try_get()` that panics on error. Both bind the module on first use and check it against what the code was
generated from; a module that drifted fails here with `ERR_REX_DRIFT` or `ERR_REX_NO_MEMBER`, naming the member.

`rex::Bound<T>` is what they return, on every backend and under mocks alike: one type that dereferences to the
module, is `Clone`, `AsRef<T>` and `Borrow<T>`, so a call site reads and lints the same everywhere:

```rust
fn describe(clipboard: &Clipboard) -> rex::Result<String> { … }

let clipboard = Clipboard::try_get()?;
describe(&clipboard)?; // `&Bound<Clipboard>` coerces to `&Clipboard`, with no lint on any backend
```

(Write `let` first: `describe(&Clipboard::try_get()?)` makes the `?` try to convert into `Clipboard`.) What it
holds underneath:

- **Apple**: a `&'static T`, free to clone. The module is bound once for the process through its linked vtable symbol
  (`rex_apple_<Class>_vtable`), and Rex's registry creates the instance on first use.
- **Android**: an `Arc<T>`, bound to the current `RexHost`. Generated code keeps it in a `rex::android::HostCache`,
  which binds again when the host changes (a host closed and another started). Holding the `Bound` keeps calling
  the host it was bound to; call `get()` again after a host change. `try_get()` fails with `ERR_REX_NO_HOST` while
  no host is started.

On Android, Rust needs nothing handed over: it finds `librex-core`, already loaded by the Kotlin runtime, and asks it
for the current host on every `get()`. Start Rex first (`RexAndroidContext.start` in `Application.onCreate`, or
`RexHost.start`), then load and call the Rust library. `Module::bind(&host)` and `bind_as(&host, name)` bind to an
explicit `rex::android::Host` (for example one built with `Host::from_raw(RexHost.apiPointer, host.nativePointer)`).

### Starting Rex in a process without React or an Activity (Android)

Every process of an app starts its own host: `Application.onCreate` runs once per process, so call
`RexAndroidContext.start(application, modules)` there in each process that calls Rex, or in a service's `onCreate`
when only that service needs it. A process that runs only a `Service` (`android:process=":name"`), with no activity
and no JavaScript runtime, works like the main one: Rust finds that process's host with `Module::get()`, calls its
modules, and hands Kotlin closures. It loads `librex-core` and the app's Rust library only, nothing of React Native.
This is the whole start of `SecondProcessService` (rex-device), declared
`<service android:name=".SecondProcessService" android:process=":second" />`:

```kotlin
class SecondProcessService : Service() {
  private lateinit var host: RexHost

  override fun onCreate() {
    super.onCreate()
    host = RexAndroidContext.start(application, MyApp.modules) // the same module list as the main process
  }
}
```

Two members' needs have named errors there, both `JavaScriptThrowable`s with codes Rust and JavaScript can match:

- `NoActivityException` (`ERR_NO_ACTIVITY`, `dev.improve.rex`): from `requireCurrentActivity()`, when no activity of
  this process is in front. `currentActivity` is `null` instead.
- `NoReactContextException` (`ERR_NO_REACT_CONTEXT`, `io.github.expo.modules.v2.react`): from `reactContext`, which a
  Rex host's modules never have, in any process. Use `androidContext` for the app's `Context`.

- Nothing is shared between processes: each has its own instances, state, closures and subscriptions. To talk to
  another process, use Android's IPC (a bound service, a `ContentProvider`); Rex does not cross processes.
- A member that needs an activity takes `requireCurrentActivity()` (`dev.improve.rex`), which throws
  `ERR_NO_ACTIVITY` in a process with none in front, or an `ActivityId` (`perActivity`, `ERR_ACTIVITY_GONE`).
- A member that reads `reactContext` fails with `ERR_NO_REACT_CONTEXT`: a Rex host's modules never belong to a React
  context, in any process. Use `androidContext` for the app's `Context`.
- If the app guards its start code with `getProcessName() == packageName`, a second process starts no host and
  Rust's calls there fail with `ERR_REX_NO_HOST`: start one for that process too.

`SecondProcessTest` (rex-device) runs a service in `:second` that starts its own host while the main process runs
one, and checks the calls, the closures, the codes and that nothing is shared.

### Tests without Swift or Kotlin: mocks

A crate that calls Swift modules links their vtables, and one that calls Kotlin modules needs a JVM and a Rex host, so
their tests would need the platform half built and running. Each generated module can call a Rust mock instead:

- **Kotlin modules** are their mocks on the Apple backend (a development Mac), with no feature: the generated API of
  a Kotlin module exists on every host, so the code that calls it compiles there as it is, with no `cfg`, and its
  tests install mocks. On the Android backend (an Android target, `jvm`, or a Linux host) it calls Kotlin, unless
  the `mock` feature is on.
- **Swift modules** are their mocks with the `mock` feature, which also makes every Kotlin module a mock on the
  Android backend.

With a mock, the generated API references no Swift symbol and no JVM, so `cargo test` runs on a machine where the
platform half was never built:

```toml
[features]
# `cargo test --features mock`: the build script then skips building and linking the Swift library.
mock = ["rex/mock"]
```

```rust
struct FakeClipboard;

impl ClipboardMock for FakeClipboard {
    fn read(&self) -> rex::Result<Option<String>> {
        Ok(Some("pasted".into()))
    }
}

#[test]
fn pastes() {
    let _mock = Clipboard::mock(FakeClipboard);
    assert_eq!(Clipboard::get().read().unwrap().as_deref(), Some("pasted"));
}
```

A Kotlin module's mock reads the same, with no feature on a Mac:

```rust
struct FakeWindows;

impl WindowsMock for FakeWindows {
    fn title(&self, activity: rex::ActivityId) -> rex::Result<String> {
        Ok(format!("window {}", activity.0))
    }
    fn set_scale(&self, value: f32) -> rex::Result<()> {  // a Kotlin `var`'s setter
        Ok(())
    }
}

#[test]
fn titles() {
    let _mock = Windows::mock(FakeWindows);
    assert_eq!(Windows::get().title(rex::ActivityId(3)).unwrap(), "window 3");
    Windows::get().emit_resized(Size { width: 1.0, height: 2.0 }); // the module's event `onResized`
}
```

- Each module gets a `<Module>Mock` trait with one method per `@Rex` member and property (and per setter of a Kotlin
  `var`), taking what the generated method takes. A member the mock doesn't implement, and every member of a module
  with no mock, fails with `ERR_REX_NOT_MOCKED`, naming the module and member.
- An async member returns a `rex::AsyncCall`: `rex::AsyncCall::ready(result)` or `rex::AsyncCall::from_future(..)`.
  A synchronous `@MainActor` member is one method that answers both `name()` and `name_now()`.
- The mock calls a closure parameter as the module would, with `closure.call((a, b))` (`AsyncClosure::call` returns
  its future). `revoke()` revokes one as dropping it does. With mocks, `rex::Closure::new` needs no Rex host.
- To keep a closure past the call, as a module keeps a tap handler or a decoder, the mock stores
  `closure.hold()`: a `rex::HeldClosure` (`rex::HeldAsyncClosure` for an `AsyncClosure`), the reference Swift or
  Kotlin would hold. It is `Clone + Send + Sync`; `held.call((a, b))` runs the closure on any thread, later, with
  typed arguments and result. It sees what the platform sees: once the owner drops or revokes its `Closure`, a call
  fails with `ERR_REX_CLOSURE_DROPPED` (`is_revoked()` says so); after the owner's `detach()`, the closure lives
  until the last `HeldClosure` is dropped, which drops the Rust function as the platform letting go does. `hold`
  and `detach` are the two halves: the module's reference and the owner giving up its own.

  ```rust
  impl RexTestMock for FakeKeys {
      fn on_key(&self, handler: &rex::Closure<(KeyEvent,), bool>) -> rex::Result<()> {
          *self.handler.lock().unwrap() = Some(handler.hold()); // kept; the call returns
          Ok(())
      }
      fn press_key(&self, code: i32) -> rex::Result<bool> {
          let handler = self.handler.lock().unwrap().clone().unwrap();
          std::thread::spawn(move || handler.call((KeyEvent { code, name: "a".into() },))).join().unwrap()
      }
  }
  ```

  The mock calls a held closure outside its own locks, as above (clone it out first): the closure may call the
  module again.
- `<Module>::get().emit_<event>(payload)` sends an event to the Rust listeners, on the calling thread. For a module,
  Kotlin or Swift, that also has a member of that name (`emitTick` beside the event `tick`), it is `emit_<event>_event`.
- `rex::mock::activity(rex::ActivityChange::Created(id))` reports an activity's lifecycle to `rex::on_activity`'s
  listeners, as Android would (section 10).
- **One test at a time, nothing left behind.** `<Module>::mock(fake)` returns a `rex::mock::Mocked` guard: keep it
  for the whole test, `let _mock = Module::mock(fake);` (`let _ = ...` drops it at once, and the compiler warns on a
  bare statement). While it lives the fake answers; dropping it, at the end of the test or when it panics, puts back
  the mock installed before (none, in a fresh test) and removes every listener subscribed to that module's events
  since, so a subscription a test leaked never hears the next test. Every guard holds one process-wide lock, so the
  tests that install mocks run one at a time while cargo runs the others in parallel: two tests never see each
  other's mocks or events (`tests/parallel.rs` in both mocks workspaces runs 25 and 16 such tests at once; without
  the lock they fail on every run). The lock is re-entrant on the test's thread: one test may mock several modules,
  or one module twice (the later guard wins until it drops). Install mocks first, from the test's own thread, before
  the code under test calls or subscribes; threads that code spawns then call and subscribe freely. A test that
  checks a module with no mock takes `let _exclusive = rex::mock::exclusive();` first.
- In mock form a Kotlin module has `get`, `try_get`, `mock`, its members and its events, but not `bind`, `bind_as`,
  `raw`, `SIGNATURES` or `EVENTS`, which need a Rex host.
- The build script sees the crate's feature as `CARGO_FEATURE_MOCK`, and should then neither build nor link the
  Swift library. Cargo unifies features, so every crate of the same build that uses `rex` gets mocks: a workspace
  whose other members call the real modules builds the mocked crate on its own (`-p`), or gives it its own workspace
  as `crates/rex-apple-mocks` and `crates/rex-android-mocks` do.
- **Buffers.** A mock build, on either backend, allocates, shares, views and frees `RexBuffer`s itself, with the
  same rules as the real ones (64-aligned zeroed memory, a reference count, `close()`, the recorded layout and its
  drift): `RexBuffer::allocate(len)` needs no host or Kotlin there, `holders()` counts the references and
  `RexBuffer::live_blocks()` the blocks alive, to check a test freed what it made. A mock hands out a buffer it keeps
  and takes the ones it is given as the module would, and a view's error converts to `rex::Error`, so a mock member
  writes `buffer.view::<Frame>()?`:

  ```rust
  impl RexBuffersMock for Buffers {
      fn frame(&self) -> rex::Result<rex::RexBuffer> {
          Ok(self.frame.clone())                     // the caller holds its own reference
      }
      fn touch(&self, buffer: &rex::RexBuffer, offset: i32, value: i32) -> rex::Result<rex::RexBuffer> {
          buffer.view::<Frame>()?.seq().set((value + offset) as u32);
          Ok(buffer.clone())
      }
  }
  ```

  On Apple a `rex::apple::RexBuf` frees its bytes with libc `free` on drop: a test needs no `libc::free` or
  `forget`. A test without the `mock` feature on the Apple backend links RexCoreC for its buffers.

## 14. Calling from Bun or Node

On macOS a Swift module library can also be a Node-API add-on. Build the module's target with the `REX_NODE`
compilation condition and a dependency on the `RexNodeAPI` product. The generated Specs and `<Crate>Types.swift` import it
under `REX_NODE` already; a file of your own that needs it imports it the same way:

```swift
// Package.swift
.target(
  name: "ClipboardModules",
  dependencies: [
    .product(name: "RexCore", package: "rex-apple"),
    .product(name: "RexNodeAPI", package: "rex-apple"),
  ],
  swiftSettings: [.define("REX_NODE")]
)
```

```swift
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
```

`@RexSpec` then also generates one Node-API function per member (`rs` ones aside). Copy the Rust crate’s
`generated/rex.json` beside the dynamic library as `rex.json`, then load it:

```ts
import { loadRexLibrary } from "@improvelabs/rexc";

const clipboard = loadRexLibrary("./libClipboardModules.dylib").module("Clipboard");
clipboard.write("hello");
clipboard.addListener("changed", (item) => console.log(item.text));
await clipboard.pick(100, { signal: AbortSignal.timeout(50) });
```

- Values convert as Expo converts them (see [hosts/node/README.md](../hosts/node/README.md)).
- An async member takes an optional trailing `{ signal }`; aborting rejects at once and cancels the Swift task.
- The host checks the vtable fingerprints against the manifest and names the member if it finds drift.
  `rex-node-types` writes TypeScript types and exports native functions with embedded fingerprint checks.
- Members that take closures, `RexBuffer`s or `SharedRef`s throw `ERR_REX_NOT_ON_NODE` on this path, and a setter
  isn't there.

## 15. Reserved names

Each module object in Bun and Node gets Expo's listener surface: `addListener`, `removeListener`,
`removeAllListeners`, `listenerCount` and `emit`. A `@Rex` member with one of those names would be lost, so loading
the library fails with `ERR_REX_RESERVED_NAME`, naming the member. Rename the member in the Rust declaration.

## 16. A Rust module called from JavaScript

Enable Rex's `js` feature. Put `#[rex::module]` on an inherent impl, register
`&Watches::REX_JS` with `rex::js::register` at startup and run the generator as above.
Use an object to tie the lifetime of an observation to the caller.

```rust
use std::sync::Arc;

#[rex::listener]
pub trait Changes: Send + Sync {
    fn changed(&self, value: String);
}

pub struct Watches;
pub struct Subscription {
    // A registration token from the event source.
    id: u64,
}

#[rex::module]
impl Watches {
    pub fn subscribe(listener: Arc<dyn Changes>) -> Subscription {
        Subscription { id: source::watch(listener) }
    }

    pub async fn read(key: &str) -> Option<String> {
        source::read(key).await
    }
}

#[rex::object]
impl Subscription {
    #[rex(get)]
    pub fn active(&self) -> bool {
        source::is_watching(self.id)
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        source::unwatch(self.id);
    }
}
```

Here `source` is your event producer. Have it store the listener and return a token.
Keeping an Arc to the subscription itself in the producer would prevent its Drop from running.
Make `unwatch` thread-safe and nonblocking. A finalizer can run on another thread.
A callback already queued can still arrive after unwatching.

```ts
const subscription = Watches.subscribe(value => console.log(value));
try {
  if (subscription.active) await Watches.read("current", { signal });
} finally {
  subscription.dispose();
}
```

Where `Symbol.dispose` is available, `using subscription = Watches.subscribe(…)` does the
same cleanup at scope exit. Reload releases the runtime's references even if the caller
forgets to dispose. Rust statics survive. An object may also have synchronous or asynchronous
methods taking `&self`. A running call keeps its own Arc until it finishes.

One listener method means a function in JavaScript. Several methods mean an object with
those methods. Rust can take a Box or Arc and call it on any thread. Pass owned values,
or borrowed values that can be copied for later delivery. Delivery always happens on a
later JavaScript turn. Exceptions go to the host's uncaught error handler.

An async call owns its inputs even when the signature borrows them. It runs on Rex's worker.
To use Tokio, install a spawner before looking up any module, for example
`rex::js::set_executor(move |task| { handle.spawn(task); })?` with an existing runtime handle.
An aborted signal rejects the promise and cancels the future. Put any necessary cancellation
cleanup in Drop. See [the runtime contract](../REX.md#16-modules-implemented-in-rust).

## 17. Services and start hooks

When your crate needs something from a crate that depends on it, declare a service: a Rust trait your crate calls and
the other crate implements. The app's generated link crate installs the implementation before any Rust runs, and
generation fails if the app links none or two.

```rust
// your crate
#[rex::service]
pub trait Greeting: Send + Sync {
    fn greet(&self, name: &str) -> String;
}

pub fn hello(name: &str) -> String {
    rex::service::<dyn Greeting>().greet(name)
}

/// Runs once when the app's Rust starts, after every service is installed.
#[rex::start]
pub fn start() { /* subscribe, install closures, ... */ }
```

```rust
// a crate that depends on yours
use your_crate::Greeting;

#[derive(Default)]
pub struct FrameGreeting;

#[rex::provide]
impl Greeting for FrameGreeting {
    fn greet(&self, name: &str) -> String { format!("Hello, {name}") }
}
```

- Re-export services, providers and start hooks at the crate root: the link crate names them `<crate>::<Name>`.
- `#[rex::service(optional)]` may have no provider; call it with `rex::try_service`. Platform flags
  (`#[rex::provide(android)]`, `#[rex::start(apple, web)]`) limit a declaration to those backends.
- `#[rex::start(host)]` runs only where the process has a host for Kotlin or Swift modules: not in the Bun and Node
  add-on or in tests, nor in an Android process that started no `RexHost`. Hooks run once per process; start one
  host per process.
- A provider's `Default` only builds its value: on Apple it runs before `main`.
- In a unit test, install a fake: `let _greeting = rex::mock::service::<dyn Greeting>(FakeGreeting);`. It is used
  until the guard drops, alongside any module mocks.

The rules, checks and codes are in [REX.md section 17](../REX.md#17-services-and-start-hooks).
