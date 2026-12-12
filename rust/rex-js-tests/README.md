# Rust modules on Hermes

The harness links the same fixed bridge as Android, registers the sample from
`rex-counter`, and loads compiled bytecode. The tests bundle the sample's generated
TypeScript. The benchmark calls the module directly through `expo.modules.Bench`.
All conversions come from the public derives and the ordinary Rust value traits.

Run these commands here on an Apple Silicon Mac with Rust, Bun, the Android project's
desktop Hermes test environment, and the release Hermes 260318099.0.9 AAR in Gradle's cache.
Set `HERMES_AAR` to use a local release archive. Its public headers match the desktop engine.
The script unpacks the matching npm compiler into `target/` unless `HERMESC` points to one.

```sh
./build.sh
./build.sh allocations
target/desktop/rex target/desktop/bench.hbc
```

The first command runs the assertions five times with two live runtimes, a close and
a reopen. A deliberate Rust panic prints a message on stderr during each pass.
The test checks the error code and calls Rust again. A second script simulates stale
fingerprints and checks the generated fallback for present and missing functions. Compile with panic unwinding enabled.
The separate allocation build counts Rust allocations and C++ calls to operator new
during 1,000 invocations of a host function with numbers and a boolean.

The benchmark reports median nanoseconds per call over 31 timed rounds after four
warmups, rotating the first case each round. Each process starts a fresh runtime.
The counter measures a synchronous function incrementing an atomic. Objects, promises
and listeners are outside this stage.

## Android arm64

Use the Rust `aarch64-linux-android` target, the NDK (default 28.2.13676358,
override with `ANDROID_NDK_HOME`) and the React Android 0.89.0 release AAR
(in Gradle's cache or at `REACT_AAR`). This builds a standalone executable for API 26+.

```sh
./build.sh android
cd target/android
adb shell mkdir -p /data/local/tmp/rex
adb push rex *.so *.hbc /data/local/tmp/rex/
adb shell 'cd /data/local/tmp/rex && chmod +x rex && LD_LIBRARY_PATH=. ./rex test.hbc --reload'
adb shell 'cd /data/local/tmp/rex && LD_LIBRARY_PATH=. ./rex drift.hbc --reload'
adb shell 'cd /data/local/tmp/rex && LD_LIBRARY_PATH=. ./rex bench.hbc'
```

## Using the bridge

Enable the `js` feature on `rex`. On Android load the Expo native library first,
then register one slice of static descriptors before reading or enumerating modules.

```rust
rex::js::register(&[&rex_counter::RustCounter::REX_JS])?;
```

A Rust function still works directly when the feature is off. Incoming slices borrow
a Rust snapshot since another argument can run a getter that changes the original.
A returned byte vector moves into the runtime's backing buffer. Interned property
identifiers and host functions stay with the runtime that created them.
