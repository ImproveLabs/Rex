//! Code that calls Swift Rexc modules, and its tests with mocks (`tests/mocks.rs`), which run with `cargo test` on a
//! machine where the Swift half was never built: `rexc`'s `mock` feature makes each declared module call a Rust
//! `<Module>Mock` instead of its vtable, so nothing links Swift.
/// The modules, declared in Rust: `#[rexc::module]` expands each into its caller API and mock, and `generated/` holds
/// their Swift Specs and types.
mod rexc;
pub use rexc::*;
mod shapes;
pub use shapes::{count_drawn, describe_all, describe_each, grow};
