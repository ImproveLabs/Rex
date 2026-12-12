//! One Rust call site for a module that both platforms implement. `sum` compiles unchanged for
//! `aarch64-apple-darwin` (it calls Swift's `Adder`) and `aarch64-linux-android` (it calls Kotlin's `AdderModule`):
//! the declaration (`declared.rs`) is the one source of both, and `Adder::add` has one shape everywhere.

mod call_site;
mod declared;
mod rust_counter;
pub use call_site::sum;
pub use declared::*;
pub use rust_counter::{CounterError, RustCounter};
