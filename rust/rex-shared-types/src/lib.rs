//! Types that this crate owns and another crate's modules use: `rust/rex-android-testkit` takes them in the members,
//! event and closure of the Kotlin `Changes` module and in its own union `Change`, and the Kotlin `Placements` module
//! of another Gradle project takes them too. This crate writes their Kotlin once
//! (`android/rex-test-extra/src/main/kotlin/rex/extra/shared/SharedTypes.kt`, package `rex.extra.shared`) and their
//! Rust codec (`types_rex.rs`); the using crate names this file in `rex_codegen::UsedTypes` and writes neither.
pub mod types;
mod types_rex;
