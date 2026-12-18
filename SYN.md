# SYN.md: how rexc-codegen reads Rust, and what it costs

Findings from profiling `rex check --all` on VRCode (649 workspace crates, 244 of them Rex crates) on 2026-12-18, the
fixes that followed, and the options for going further. Every number here was measured on Leon's M-series Mac, which
was shared with other agents: load averages ran from 50 to 190 on 12 cores, so wall times are noisy and CPU times are
the steadier measure.

The measurements were made on 0.10.0, where the Node CLI was `rex` and the binary `rex-codegen`; VRCode still runs
that release, so its commands keep those names below. 0.11.0 renamed them `rexc` and `rexc-codegen`, the
attributes `#[rexc::…]` and REX.md to REXC.md.

## 1. What was slow

`rex check --all` (and `rex generate --all`, which reads the same way) took 4 to 12 minutes on VRCode. The Node
CLI starts `rex-codegen` twice: once for the 73 crates the app names (modules and `link.crates`) and once, with
`--declared-only`, for the 167 crates it finds in the Cargo workspace.

| `rex-codegen` 0.10.0 | Wall | CPU (user + sys) |
| --- | --- | --- |
| 73 named crates | 75–98 s | 32 s |
| 167 discovered crates | 198–724 s | 108 s |

`cargo metadata` was not the cost: each call took about 1.5 s, and `rex-codegen` already ran it once per workspace.
Sampling the process put nearly all of the time in `read_with` → `walk` → `read_with`. The time went to `realpath`
(`canonicalize`), file opens, `stat`, `proc_macro2` lexing, `syn` parsing and allocation.

### The cause: no memory between crates

`read_with` read a crate's sources and then, recursively, every Rex path dependency's. Nothing was kept between calls:

- each crate in a run re-read its whole dependency tree, so a crate that 100 others depend on was parsed 100 times;
- within one crate, `seen` only removed duplicates among its direct dependencies, so a diamond (A → B → D,
  A → C → D) parsed D once per path;
- every path dependency was parsed in full even when it declared nothing, only to find that out.

A model of the reads over VRCode's dependency graph gave about 110,000 crate reads and 3.1 GB of Rust parsed for
17 MB of distinct source, about 185 times over. The model was approximate: it guessed which crates declare Rex
items from their text.

## 2. What changed

### Each crate is read once per thread (f487a34e)

- `share_metadata()` now also turns on a cache of crate reads for the calling thread, keyed by canonical manifest
  path and by whether the crate was read as a root. `Project::dependencies` became `Vec<Rc<Project>>`.
- The `cargo metadata` cache became one store for the process, behind a `Mutex` held while Cargo runs, so threads
  that need the same workspace wait for one run.
- `generate` is split in two. `plan` reads and renders without writing and returns a `Plan`, which can be sent
  between threads. `Plan::apply` then writes on one thread, in the order the crates were given. `apply` refuses a file
  that another crate in the same run already wrote. Before, the second crate found the first one's header on disk;
  now that both are planned before either writes, `apply` has to check.
- `rexc-codegen` plans its manifests on a rayon pool (8 MiB stacks, the main thread's size) and calls
  `share_metadata()` on each worker.

### A path dependency is read only if it depends on `rexc` (cc13945f)

This is Rex's version of Nitrogen's `.nitro.ts`. Nitrogen marks spec files by name because a TypeScript interface
looks like any other. Rex declarations already carry their own marker (`#[rexc::module]`, `#[derive(rexc::Record)]`),
but the macros only compile in a crate that depends on `rexc`. So the dependency is the boundary:

- a path dependency without a normal (`kind = null`) dependency on the `rexc` package is skipped without opening its
  sources;
- a crate named for generation (`root_project`) is still read either way;
- REXC.md and `docs/WRITING-A-MODULE.md` say that a Rex crate is one that depends on `rexc`, and the fixtures in
  `rexc-codegen/tests` that declare items now depend on it too, as a crate that compiles must.

On VRCode, the only file outside a `rexc`-dependent crate that names a Rex attribute does so in a comment
(`xr-app/core/src/jni_boot.rs`). In the Rex repository, `rexc`, `rexc-decl` and `rexc-macros` mention the
attributes only in doc comments.

### Results

Both groups produce the same output as 0.10.0, checked byte for byte against VRCode's committed generated files.
All 65 `rexc-codegen` tests pass. Three of them run `tsc`; TypeScript 6 refuses a file named on the command line when a
`tsconfig.json` is present (TS5112), so they need `TSC` pointing at a wrapper that adds `--ignoreConfig`. The tests
should pass that flag themselves.

| Load ~55 | 73 named crates (wall / CPU) | 167 discovered crates (wall / CPU) |
| --- | --- | --- |
| 0.10.0 | 98 s / 32 s (at load ~70) | 724 s / 108 s (at load ~190) |
| 1 thread | 3.3 s / 1.7 s | 3.4 s / 1.5 s |
| 2 threads | 3.1 s / 2.1 s | 3.9 s / 2.1 s |
| 4 threads | 2.8 s / 2.7 s | 4.0 s / 3.3 s |
| 12 threads (the default) | 2.8 s / 4.2 s | 4.4 s / 5.5 s |

Caching made the difference. Threads no longer help: one run's reading and rendering costs about a second of CPU,
and wall time is mostly fixed costs (`cargo metadata`, process start, waiting for a core). Twelve threads save half a
second on one group, lose a second on the other, and use three to four times the CPU, because each thread re-reads the
crates its own crates share (§3).

## 3. Why one cache cannot be shared across threads

The threads cannot share parsed crates because a `Project` cannot cross threads:

- **`proc_macro2` types are neither `Send` nor `Sync`, by design.** Inside a proc macro they wrap the compiler's
  `proc_macro` handles, and the type is the same outside one. Every `syn` value inherits this.
- **Spans with `span-locations` are thread-bound in practice.** `rexc-decl` turns on `span-locations` so codegen can
  report line and column. In `proc_macro2`'s fallback mode, a span is a pair of offsets into a `SourceMap` that is
  `thread_local`. A span read on another thread would look up the wrong file, so `unsafe impl Send` would be
  unsound, not just impolite.
- **Spans and `syn` values are stored almost everywhere.** It is not only `Constant::item` (`ItemConst`),
  `record_fields` and `union_fields` (`syn::Field`) and `Member::throws` (`syn::TypePath`). `ModuleDecl`, members
  (`Member::returns_syntax`), parameters (`Parameter::syntax`), services, providers, start hooks, listeners, Rust modules (`self_ty`,
  `return_ty`, `error`), tagged unions, error codes and `Diagnostic` all hold `Span`s.

Making `Declarations` `Send` therefore means giving `rexc-decl` a second form of every declaration for codegen:
positions resolved to file, line and column as soon as a file is read, and types as Rex's own `TypeRef` or source
text. The macros still need the original spans to point `compile_error!` at a token. That touches most of
`rexc-decl` (about 4,000 lines, 155 `syn::` references, 107 span uses) and much of codegen's 7,000. Its benefit is
only the extra CPU of the multi-threaded run in §2's table, which running on one thread already avoids.

## 4. Other parsers

Swapping parsers makes crates shareable across threads, but costs more than it buys:

- **rust-analyzer's parser (`ra_ap_syntax`).** Its green trees are `Arc`-based and shareable between threads. It is
  lossless and tolerates errors. But:
  - The `ra_ap_*` crates are published about weekly as 0.0.x, with breaking changes and a recent-Rust requirement.
    `rexc` is on crates.io, so its users would inherit that churn.
  - It is heavier for the macro crate to compile than `syn`.
- **`tree-sitter-rust`.** Its trees can be shared too, but it is a C library with an untyped tree.

Either way, `rexc-decl` (about 4,000 lines) and the parsing in `rexc-macros` (about 2,900 lines, 86 `syn::`
references) would be rewritten, and every declaration rule re-verified. Using a second parser in codegen alone would
break REXC.md's rule that "a declaration cannot mean one thing to `rustc` and another to the generator": the macros
must parse what rustc hands them, which is a `proc_macro::TokenStream`.

A macro *can* stringify its input and parse that with `ra_ap_syntax`. But it then loses the spans that put Rex's
errors at the offending token (107 places in `rexc-decl`, 38 more in the macros and codegen). Its output is no longer
built from the user's tokens either, so rustc errors inside it point at the attribute, and rust-analyzer's
go-to-definition through it gets worse.

Reading is no longer the cost, so neither swap is worth it. Keep `syn`.

## 5. Recommended next steps

1. **Default to one thread.** Set the rayon pool to one thread unless asked otherwise. Keep `plan` / `apply`: they
   cost nothing and leave the door open.
2. **One process and one `cargo metadata` per `rexc check --all`.** Today the Node CLI runs `cargo metadata` three
   times itself, then starts two `rexc-codegen` processes that each run it again. One process could take
   `--declared-only` per manifest, saving 2–3 s, now the largest share of a run.
3. **Fix the TypeScript 6 test invocations** (`--ignoreConfig`, or run `tsc` in a directory with no
   `tsconfig.json`).
4. **Release.** VRCode runs the prebuilt `@improvelabs/rexc-darwin-arm64` 0.10.0 and sees none of this until a Rex
   release, which happens when the `production` branch is pushed.

## 6. In VRCode, outside Rex

These are slow for reasons Rex does not control:

- **Two tools run the whole workspace's codegen.** `configs/mac/service/service-rex.ts` runs `rex generate --all`
  before every Desktop service build (`vpx _tauri`, `vpx _mac-service`, `vpx _dev`'s Swift rebuilds). Its own comment
  names the three crates it needs (`desktop-service/rex`, `desktop-service/mac_types`, `connection/protocol/display`).
  `configs/native-module/native-module.ts` does the same after scaffolding a module.
- **The cargo-test generators compile large dependency graphs.** `frame-ops-layout`, `capture-picture` and
  `frame-synthetic-tapes` (`configs/generated-stamps/generators.ts`) compile 420, 576 and 744 crates, including
  turso, tokio, wgpu and yrs, to write one Kotlin or tape file each. `frame-packet-views` compiles 12. Moving each
  emitter into a crate that depends only on the layouts it reads would fix that.
- **Cargo runs at the lowest priority.** `vpx _cargo` runs builds at `nice 10` and lowers them to 18 once the load
  passes twice the core count, which on this Mac is nearly always. That is deliberate, to protect other agents' work.
