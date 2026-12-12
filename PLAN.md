# Plan

Work not done yet, as designs. [docs/STATUS.md](docs/STATUS.md) lists what is done and how it was checked.

## Android

Records as closure arguments without boxing, for closures called every frame at 120 Hz.

### Record closure arguments

**Today.** A closure of primitives only crosses without boxing: a Kotlin `fun interface` of `Int`, `Long`, `Float`,
`Double` and `Boolean` calls Rust with 64-bit slots (0 bytes a call; WRITING-A-MODULE.md, section 7). A closure that
takes a record, such as `(KeyEvent) -> Boolean`, still goes through a Kotlin `FunctionN`: its `invoke(Any?)` boxes
the result, and the arguments go through the thread's binary buffer (16 bytes and about 170 ns a call on an emulator).

**Design.** A `fun interface` whose method takes `@Record`s and primitives gets the same descriptor factory, with the
records written into the thread's binary buffer by their generated codec and the primitives in slots: one static
native method `(RustFunction, pointer, slots..., length)`, no `Any?` and no boxed result. The Rust side decodes the
records as a closure does today; only the Kotlin side of the call changes.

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

### Platform objects on Bun and Node

Swift passes `SharedRef<T>` to Rust (DESIGN.md, "Platform objects"), but the Node half has no form for one: such a
member throws `ERR_REX_NOT_ON_NODE`, and such an event isn't delivered there. A form would wrap the object in a
JavaScript object that holds one retain and releases it in its finalizer.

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

### Swift unions in JavaScript, Bun and Node

A `@RexUnion` with a tag or a case of two or more values has no JavaScript form under Expo (`ERR_REX_NOT_IN_JAVASCRIPT`),
and the Node half passes no union (`ERR_REX_NOT_ON_NODE`). To do: Android's JavaScript shape (a tag as its name, one
value as itself, a record case as an object) in both, and union types in `rex-node-types`.

## Bun and Node

### Publishing `@improvelabs/rex`

The package is not published. Its entry points are TypeScript (`src/index.ts`, `src/typegen.ts`, the `rex-node-types`
bin), which Bun runs as is; Node strips types only outside `node_modules`, so an installed copy would not load under
Node. Before publishing: build JavaScript and declaration files into `dist/` and point `exports`, `bin` and `files` at
them, keeping the TypeScript sources for Bun through an export condition. Closures and `RexBuffer` parameters on the
Node half are also still missing (`ERR_REX_NOT_ON_NODE`).
