//! One Rust call site for a module that both platforms implement. `sum` compiles unchanged for
//! `aarch64-apple-darwin` (it calls Swift's `Adder`) and `aarch64-linux-android` (it calls Kotlin's `AdderModule`):
//! the declaration below is the one source of both, and `Adder::add` has one shape everywhere.

/// Adds two numbers, on the platform.
#[rex::module(kotlin = "rex.test.AdderModule", swift = "Adder")]
pub trait Adder {
    /// The sum of `a` and `b`, wrapping on overflow.
    fn add(&self, a: i32, b: i32) -> i32;
}

/// `Adder.add(1, 2)` on whichever platform this is built for.
pub fn sum() -> rex::Result<i32> {
    Adder::try_get()?.add(1, 2)
}
