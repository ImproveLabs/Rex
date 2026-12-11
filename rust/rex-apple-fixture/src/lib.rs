//! The typed Rust API of the Swift `RexAppleFixture` module, generated from its Swift source.
#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated;
pub use generated::*;

/// The modules that exist only in the Expo build of the fixture (`scripts/check-expo/fixture`): a `Module` subclass.
#[cfg(rex_expo)]
#[allow(dead_code, unused, non_snake_case, clippy::all)]
pub mod expo {
    include!(concat!(env!("OUT_DIR"), "/expo_generated.rs"));
}

/// The layouts the buffer scenarios share with Swift, and Rust's half of a frame.
pub mod buffer_layouts;
