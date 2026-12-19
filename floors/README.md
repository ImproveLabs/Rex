# Floors

The fastest each operation Rexc exposes can be on each platform, whatever Rexc does: for every operation several
mechanisms were measured and the cheapest kept. These are the targets Rexc is held to. Measured 2026-12-18/19.

- `apple/`: Rust ↔ Swift on an M2 Max (macOS 26). Rexc's own benches ran in the same session (`rexc-today/`,
  `cargo bench -p rexc-apple-fixture`), so Apple ratios compare like with like.
- `android/`: JNI on HotSpot (JDK 17, macOS) and ART on a Meta Quest 3 (API 34, awake, 1.65–1.92 GHz, JIT warm),
  Gradle-free (`app_process` with a dex in `/data/local/tmp`). No emulator was running, so there is no emulator
  column. Rexc's Android numbers are from docs/STATUS.md, other sessions and builds.
- `js/`: Node-API, bun:ffi and V8 Fast API on Bun 1.4.5 and Node 26.15.1, JSI on desktop Hermes 260318099.0.9, and
  wasm in Bun, Node and Camoufox (Firefox 158). Rexc's numbers are from docs/STATUS.md and
  `crates/rexc-js-tests/performance.py`.

The Mac was shared and loaded (load 9–76 on 12 cores) throughout. Single-thread numbers are minimums and stable;
anything that crosses threads (async, main actor, events across threads) is inflated and must be rerun on a quiet
machine before it becomes a target. Each folder's results and the agents' detailed tables are in its `results/`.

## Floors against Rexc

ns per operation unless marked. Ratio = Rexc ÷ floor.

| Operation | Platform | Floor (mechanism) | Rexc today | Ratio |
| --- | --- | --- | --- | --- |
| Rust → platform sync call | Apple | 0.92 (one `bl` to the `@c` thunk) | 0.92–1.2 | 1.0–1.3× |
| | Quest | 77 (`CallStaticIntMethodA` + per-call attach) | 186.6 (older R8 build) | 2.4× |
| Property get | Apple | 0.92 (`let` or `@exclusivity(unchecked)`; a plain `var` pays 3.4 for `swift_beginAccess`) | 0.9–1.23 | ≈1× |
| Kotlin → Rust call | Quest | 2.5 (`@CriticalNative`; plain `external` 32) | not measured | — |
| JavaScript → native sync call | Bun | 1.54 (bun:ffi; Node-API 22–36) | 123 | 80× |
| | Node | 2.9 (V8 Fast API; Node-API 9.5–22) | 112 | 38× (5× vs Node-API) |
| | Hermes | 13–31 (HostFunction) | 56.3 (Rust module) | 1.8× |
| String echo, 16 B ASCII | Apple | ≈57 | 163–168 | 2.9× |
| String echo, 16 non-ASCII chars | Apple | 46 (stdlib SPI) / 77 (public API) | 563–605 | 7–12× |
| String echo, 1 KiB ASCII | Apple | 109–121 | 1093–1213 | ≈9× |
| String echo, 1 KiB non-ASCII | Apple | 91 (SPI) / 1059 (public) | 6093–7771 | 6–67× |
| `greet(String)` | Quest | ≈290 (`NewStringUTF` + call + `GetStringUTFRegion`) | 1560 | ≈5× |
| String echo, 16 B | Bun / Node / Hermes | 33 / 20 (Node-API 36) / 51 | 209 / 255 / 179 | 6× / 7–13× / 3.5× |
| String echo, 1 KiB | Bun / Node / Hermes | 109 / 90 / 88 | 423 / 466 / 1390 (2000 chars) | 3.9× / 5.2× / ≈9× |
| Bytes echo, 1 KiB | Apple | 149 (`[UInt8]`, 1 alloc a side) | 324 | 2.2× |
| Record round trip (string, list, bool, double?) | Apple | 195 (`repr(C)` views) | 404–427 | 2.1× |
| Scalar record | Apple | 1.53 (by value in registers) | buffer ABI, not measured | — |
| | Quest, Rust → Kotlin | 149 flattened args (383 and 40 B as a data class) | not measured | — |
| 100 scalar records | Apple | 73 (pointer + length) | 3114–4398 (`Polygon(100)`) | 40–60× |
| Record to JavaScript | Bun / Node / Hermes | 201 / 158 (cached JS factory) / ≈280 | 636 / 1640 / 817 | 3× / 10× / 2.9× |
| Swift → Rust closure `(Int) -> Int` | Apple | 0.92 (C function pointer + context) | 13.6 | 15× |
| Kotlin → Rust closure `(Int) -> Int` | Quest | 2.5 (`fun interface` → `@CriticalNative(handle, x)`) | not measured on Quest (slot path; lambda path 273–318) | — |
| Kotlin → Rust record closure | Quest | 17.0 (`@CriticalNative`, handle + 10 primitives) | 497 (`(KeyEvent) -> Boolean`, 16 B) | 29× |
| Event to one Rust subscriber, small record | Apple | 1.03 (C struct by pointer, subscriber behind an atomic pointer) | ≈77, 1 alloc | ≈75× |
| | Quest | 3.1 (`@CriticalNative`) | not measured | — |
| 100k events from another thread | Bun / Node | 2.7 / 5.6 ms (one wake per batch, payloads in shared memory) | 60.4 / 139 ms | 23× / 25× |
| Async call that completes without suspending | Apple | 311 (`Task.immediate`, completes inline, 4 allocs) | 7950 (`clear()`) | ≈25× |
| | Quest | 219 (stdlib `startCoroutine`; kotlinx Unconfined 1122) | not measured | — |
| Async call that suspends | Apple | 2.8–3.2 µs (Rust spins) / 5.5 µs (Rust parks) | not measured | — |
| | Quest | 885 (spin) / ≈15 µs (futex, ≈7 µs a wake) | not measured | — |
| Async, one at a time | Bun / Node | 1.19 / 2.35 µs (one TSFN or `uv_async` draining a queue) | 15.2 / 20.5 µs | 13× / 8.7× |
| Async, 256 in flight | Bun / Node | 237 / 250 (batched wake) | 1.68 / 2.90 µs | 7× / 12× |
| Background thread → main thread | Apple | 1.2 µs (`dispatch_async_f`, spin) / 5.1 µs (blocking) | 13.5 µs | 2.6–11× |
| Already on the main thread | Apple | 1.23 (`pthread_main_np` + call) | not measured | — |
| Platform object clone + drop | Apple | 4.2 (`swift_retain`/`swift_release`) | ≈5.2 (`objc_retain`) | ≈1× |
| Rust holds a Kotlin object | Quest | 157 global ref pair (2.3 µs with 4 threads); 91 local ref | not measured | — |
| Buffer field, Rust | Apple / Quest | 0.33 / 0.6 | 0.52 / 1.06 | 1.6–1.8× |
| Buffer field, platform | Apple / Quest | 0.79 / 17.9 (direct `ByteBuffer`; 2.5 with a pinned `int[]`, hidden API) | 0.92 / 22.0 | ≈1.2× |
| Buffer hand-over Kotlin → Rust / Rust → Kotlin | Quest | 2.5 / 72 | 703 / 215 | 280× / 3× |
| 1 MB shared block | Apple | 102 (malloc) | 83 (reused block) | <1× |
| Error result | Apple | 7.4 (typed `throws`, 0 allocs) | +430–480 over Ok, +3 allocs | ≈60× |
| Service call, module lookup | Rust | 0.92 (`OnceLock<&dyn>`, atomic load) | not measured | — |
| Library load to first call | Bun / Node | 0.28 ms | 6.11 / 2.40 ms | 22× / 8.6× |

Not measured on any side: Rexc on web (wasm floors are in `js/`), the Android emulator, Hermes on a device, a
physical iOS device.

## What the floors say

- **At the floor already:** Apple sync calls and properties, Rust and Swift buffer field access, platform-object
  retains, shared blocks.
- **The irreducible parts:** a call and return; one JNI upcall on ART (≈77 ns, of which the per-call attach Rexc needs
  for coexistence is 6.7 ns, against 70 ns for `GetEnv`); a malloc and copy per string side; one cross-thread wake
  (≈2 µs on the Mac, ≈7 µs on the Quest) for anything that suspends.
- **The largest gaps** come from a few mechanisms: Node-API where bun:ffi or V8 Fast API exist; an encoded buffer
  where a C struct, pointer + length or flattened arguments would do (events, lists of records, scalar records,
  record closures, errors); Expo's UTF-16 string layout and re-validating text both sides already know is valid;
  tasks and parks where an async member completes inline; plain JNI natives where `@CriticalNative` applies.

## Rerun

```sh
# Apple
cd floors/apple && cargo run --release -p floors -- [groups 1–12] && cargo run --release -p rexc-today
(cd crates && cargo bench -p rexc-apple-fixture --bench calls --bench buffers)
# Android (no Gradle)
floors/android/build.sh
floors/android/run-host.sh > floors/android/results/hotspot.tsv
ANDROID_SERIAL=quest-3:5555 floors/android/run-device.sh > floors/android/results/quest3.tsv
python3 floors/android/merge.py
# JavaScript hosts
cd floors/js && ./build.sh && node run.mjs --browser
```
