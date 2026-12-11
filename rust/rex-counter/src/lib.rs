//! One Rust call site for a module that both platforms declare. `sum` compiles unchanged for
//! `aarch64-apple-darwin` (it calls Swift's `Adder`) and `aarch64-linux-android` (it calls Kotlin's `AdderModule`):
//! the generated `Adder` has one `add(i32, i32) -> rex::Result<i32>` with a body per platform.
#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated;
pub use generated::Adder;

/// `Adder.add(1, 2)` on whichever platform this is built for.
pub fn sum() -> rex::Result<i32> {
    Adder::try_get()?.add(1, 2)
}
