//! Types that this crate owns and another crate's modules use: `rust/rexc-android-testkit` takes them in the members,
//! event and closure of the Kotlin `Changes` module and in its own union `Change`, and the Kotlin `Placements` module
//! of another Gradle project takes them too. This crate writes their Kotlin once (`generated/android/kotlin`, package
//! `rexc.extra.shared`); their codecs are the derives'. A using crate depends on this one and writes neither.
pub mod types;
