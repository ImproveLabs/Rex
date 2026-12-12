//! The modules of the Swift `RexAppleFixture` library, declared in Rust (`declared.rs`), which the end-to-end tests
//! call.
mod declared;
pub use declared::*;

/// The layouts the buffer scenarios share with Swift, and Rust's half of a frame.
pub mod buffer_layouts;
