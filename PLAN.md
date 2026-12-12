# Plan

Work not done yet, as designs. [docs/STATUS.md](docs/STATUS.md) lists what is done and how it was checked.

## Android

primitive closures without boxing, and closures called every frame at 120 Hz.

### Primitive closure shapes

**Today.** A function-typed parameter takes a Kotlin `FunctionN`. Kotlin's generic `invoke(Any?): Any?` boxes every
primitive argument and result, and Rex's lambda (`RustFunction`'s `Lambda1`…) writes them through the thread's binary
buffer before its one JNI downcall. An `(Int) -> Int` call from Kotlin into a Rust closure allocates 32 bytes per call
(measured with `Debug.getThreadAllocSize` in `ArtBenchmarkTest`). It takes 83.5 ns on an Android emulator (API 36,
release) and 318 ns on a Meta Quest 3 (release build). A `(KeyEvent) -> Boolean` takes 497 ns on the Quest 3. At 120 Hz
with several closures a frame, the allocation is what matters: it feeds the collector on the frame thread.

**Shapes to add first**: `(Int) -> Int`, `() -> Unit`, `(Long) -> Unit`, `(Float) -> Unit`, `() -> Boolean`. Each needs:

1. **A Rex fun interface per shape**, in `dev.improve.rex`, with a primitive signature that Kotlin compiles without
   boxing: `fun interface RexIntToInt { fun invoke(value: Int): Int }`, `RexAction`, `RexLongSink`, `RexFloatSink`,
   `RexCondition`. A module declares the parameter with that type (`@Rex fun onScroll(f: RexFloatSink)`); a plain
   Kotlin lambda converts to it by SAM conversion, so Kotlin callers write the same code.
2. **Compiler-plugin type support.** The plugin's type model (`RexSurface.kt`, the checkers) accepts these
   interfaces in `@Rex` signatures, gives each a shape code, and rejects them in `@JS` members unless Expo's
   `FunctionConverter` can produce one (JavaScript calls through the boxed path, which is acceptable: JavaScript is
   not on the frame path).
3. **Manifest kinds.** A new type kind in the manifest (`"kind": "primitiveFunction", "shape": "I>I"`), so the
   canonical text stays `fn(i32)->i32` and an Apple module's `(Int32) throws -> Int32` still agrees with it.
4. **Codegen.** `rex-codegen` maps the kind to the same `&rex::Closure<(i32,), i32>` Rust already uses; only the
   Android call path differs. No Rust caller changes.
5. **A C++ primitive JNI path.** `librex-core` registers one native method per shape on a `RustFunction` subclass
   that implements the interface (`external fun invoke(pointer: Long, value: Int): Int`), which calls the Rust closure
   with C scalars through a new `rex_api` entry, appended. No buffer, no boxing, no `jobject` for the arguments.
6. **An allocation test.** In `rex-device`, a test calls each shape 100,000 times on ART and asserts 0 bytes per call
   from `Debug.getThreadAllocSize`, release build, after warm-up. The same test runs the generic path and asserts it
   still works.

Records as closure arguments (`(KeyEvent) -> Boolean`) stay on the buffer path; a record shape would need the buffer
path without the boxed `Any?`, which is the next step once the primitive shapes are done.

### Extern types in the generator

An opt-in mapping that lets the generated Rust API use a type the app already has, instead of the generated struct:

```toml
# rex-codegen.toml, beside the build script; read by rex_codegen::sync and the CLI's --config
[extern.Point]                       # the record's manifest name
rust = "glam::Vec2"                  # the Rust type used in the API
codec = "crate::codecs::Vec2Codec"   # implements rex::Encode + rex::Decode for the manifest's layout
```

- **Codec requirement.** The generator does not know the Rust type's layout, so the mapping names a codec type that
  implements `rex::Encode` and `rex::Decode` for the record's wire layout (fields in manifest order, Expo's binary
  format). The generator emits a compile-time assertion that the codec's declared canonical text
  (`const CANONICAL: &str`) equals the manifest's, so a record that changes fails to build rather than misreads.
- **Both-platform agreement.** An extern mapping applies to a record by name on both platforms. Generation still
  compares the Apple and Android canonical texts of the record first and fails on a mismatch, exactly as for a
  generated record; the mapping replaces only the Rust type, never the check.
- Opt-in per record, never inferred; a mapped record has no generated struct.

### Platform objects on Apple (Swift's half)

Android passes platform objects as `SharedRef<T>` (DESIGN.md, "Platform objects"; done). On Apple, Rust's half exists
(`rex::SharedRef`, one retain of the object) and the design is fixed: a `@Rex` member declaring Expo's
`SharedRef<PointerType>` crosses as the carried `pointer`, +0 as an argument and +1 as a result
(`Unmanaged.passRetained`), in the member's buffer as an `i64`; Rust's codec already reads and writes that. Missing: the
`@Rex` macro accepting `SharedRef<T>` in signatures (it rejects shared objects today), the generated thunks' wrapping of
a received pointer in a `SharedRef` subclass, `kind: sharedRef` in the Swift manifest, and a test with an `IOSurface` or
`CAMetalLayer`.

### JavaScript access to buffer memory

On Android, Expo Modules 2.0 v0.3.2 has no `ArrayBuffer`: a `RexBuffer` reaches JavaScript as an opaque shared object.
What Expo would need: a JSI `MutableBuffer` over a direct `ByteBuffer`, a converter that returns it as an
`ArrayBuffer`, and Hermes `NativeState` to recover it on the way back. On Apple, Hermes V1 copies an `ArrayBuffer` that
JavaScript passes to native code (`tryGetMutableBuffer` returns null and there is no fallback), so JavaScript can read
and write a `RexBuffer` but cannot hand it back; Rex refuses a foreign `ArrayBuffer` with `ERR_REX_BUFFER_NOT_REX`
instead of copying. Both wait for Expo; Rex will not add its own JavaScript mechanism.

### Views under `@RexModule`

`@RexModule(views = …)` is accepted and passed through to Expo, but a view's props and functions are JavaScript-only.
Design: `@Rex` on a view function exposes it to Rust with the view's tag as the first argument, resolved on the main
thread; view props stay JavaScript-only. Not started on either platform.

### A second Android process

`RexAndroidContext.start` runs in each process that calls it, and `librex-core` has one current host per process.
An app with a `:service` process gets a second, independent set of instances there. Nothing crosses processes, and
nothing has been tested in a second process. To do: a device test in a second process, and documentation of which
modules may run there (none that assume the main process's activities).

## Apple

### Main-actor calls from Bun and Node

The Node half calls from the JavaScript thread, which is the main thread, so a sync `@MainActor` member runs in place
and an async one starts on the main actor at once (`Task.immediate` on macOS 26 and later). Measured from Bun with the main run loop pumped, an async `@MainActor` member
that does not suspend took 35.4 µs (19.2–103) when Rex awaited `MainActor.run` from a global-executor task, against
NodeSwift's 13.2 µs; started on the main actor directly it takes 1.96 µs, against NodeSwift's 12.0 µs (docs/STATUS.md). What remains for a member that
suspends: its continuation is a main-queue job, and the host must drain the main queue while JavaScript waits; Bun and
Node do not, so the host pumps it from a timer. Integrating the main queue with the host's event loop would remove
that latency.

### Two Rex libraries in one process

Two Swift dynamic libraries that each link `RexCore` statically give the process two copies of RexCore's
Objective-C classes; the Objective-C runtime warns, and which copy a lookup finds is undefined. Design: ship `RexCore`
as one dynamic library that every Rex library links, or rename its Objective-C classes per library with a
compile-time prefix.

### Release builds and `-internalize-at-link`

Swift marks public symbols, including the `@_cdecl` vtables, as not dead-strippable. Without `-Xfrontend
-internalize-at-link`, every module's thunks stay in a release binary. Today each consumer adds the flag by hand
(`OTHER_SWIFT_FLAGS`). To do: set it from the RexCore podspec and document it for SwiftPM, or emit the vtables so
they need no flag.

### Data-carrying enums

The Apple manifest has no unions: only a `RexEnum`, which crosses as its raw value, maps to Rust, so a Swift `enum`
with associated values has no Rex form. Design:
map it to the same manifest union kind Android's `@Union` uses (a member index, then the payload), so one Rust enum
serves both platforms, and support it in the Node half's conversions.

### Swift records generated from Rust

`rex-codegen swift-record <Name> <field:RustType>...` prints a `@RexRecord` for one record. To do: generate every
record of a Rust crate (as `rex_buffer::codegen` does for layouts), written with `--check`, so a record declared in
Rust has one source.

### Mocks so Rust tests link without Swift

A Rust crate that calls Rex modules links the Swift vtables, so its unit tests need the Swift library. Design: a
generated `mock` feature that replaces each module with a Rust trait object the test installs (`Adder::mock(...)`),
keeping the generated method signatures.

### Swift 5 language mode

`rex-apple` is built and tested only in Swift 6 language mode (`swiftLanguageModes: [.v6]`), and the expansions rely
on Swift 6 concurrency checking (`Sendable` closures, isolation attributes). A module in Swift 5 mode is untested. To
do: build the fixtures in Swift 5 mode, fix what the expansions need, and keep one Swift 5 module in the test suite.

## Bun and Node

### Publishing `@improvelabs/rex`

The package is not published. Its entry points are TypeScript (`src/index.ts`, `src/typegen.ts`, the `rex-node-types`
bin), which Bun runs as is; Node strips types only outside `node_modules`, so an installed copy would not load under
Node. Before publishing: build JavaScript and declaration files into `dist/` and point `exports`, `bin` and `files` at
them, keeping the TypeScript sources for Bun through an export condition. Closures and `RexBuffer` parameters on the
Node half are also still missing (`ERR_REX_NOT_ON_NODE`).
