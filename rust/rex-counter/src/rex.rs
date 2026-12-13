use crate::rust_counter::{CounterError, RustCounter};

/// Adds two numbers, on the platform.
#[rex::module(kotlin = "rex.test.AdderModule", swift = "Adder")]
pub trait Adder {
    /// The sum of `a` and `b`, wrapping on overflow.
    fn add(&self, a: i32, b: i32) -> i32;
}

#[rex::module]
impl RustCounter {
    /// Advances a counter by the supplied step, defaulting to one.
    pub fn next_value(current: i32, step: Option<i32>) -> Result<i32, CounterError> {
        crate::rust_counter::next_value(current, step)
    }
}
