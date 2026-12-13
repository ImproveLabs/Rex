//! One Rust call site for a module that both platforms implement. `sum` compiles unchanged for
//! `aarch64-apple-darwin` (it calls Swift's `Adder`) and `aarch64-linux-android` (it calls Kotlin's `AdderModule`):
//! the declaration (`rex.rs`) is the one source of both, and `Adder::add` has one shape everywhere.

mod call_site;
mod rex;
mod rust_counter;
pub use call_site::sum;
pub use rex::*;
pub use rust_counter::{CounterError, RustCounter};
