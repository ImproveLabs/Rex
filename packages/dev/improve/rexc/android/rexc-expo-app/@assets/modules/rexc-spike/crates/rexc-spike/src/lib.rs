//! The spike module's Rust side. Everything it calls comes from its declaration (`rexc.rs`), which
//! `#[rexc::module]` expands into the caller API. JNI is spoken by hand (a few JNIEnv functions).

/// The module, declared in Rust: `#[rexc::module]` expands its caller API here, and `generated/android/kotlin` holds its Kotlin
/// Spec and records.
mod rexc;

mod benchmark;
mod calls;
mod closures;
mod jni;
mod pulse;

pub use benchmark::*;
pub use calls::*;
pub use closures::*;
pub use pulse::*;
