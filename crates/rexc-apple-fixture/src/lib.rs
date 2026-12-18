//! The modules of the Swift `RexcAppleFixture` library, declared in Rust (`rexc.rs`), which the end-to-end tests
//! call.
mod rexc;
pub use rexc::*;

/// The layouts the buffer scenarios share with Swift, and Rust's half of a frame.
pub mod buffer_layouts;
