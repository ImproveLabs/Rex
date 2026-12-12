//! Code that calls Kotlin Rex modules, and its tests with mocks (`tests/mocks.rs`), which run with `cargo test` on a
//! machine with no JVM: on the Apple backend (a Mac) a Kotlin module's API is its mock, feature or not, and
//! `rex`'s `mock` feature makes every module a mock on the Android backend too. Nothing here is written for tests.
/// The modules, declared in Rust: `#[rex::module]` expands each into its caller API and mock, and `generated/` holds
/// their Kotlin Specs and types.
mod declared;
pub use declared::*;
mod rex_test;
pub use rex_test::{
    bump, count_ticks, describe_activities, greet_centre, greet_centre_with, later_plus_one, twice_doubled,
};
