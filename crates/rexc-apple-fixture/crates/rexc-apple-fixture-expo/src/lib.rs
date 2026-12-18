//! The modules of the Swift fixture that exist only with expo-modules-core (`rexc-apple/scripts/check-expo/fixture`):
//! a crate apart from `rexc-apple-fixture` because a Spec lands in the Swift sources that implement it, and these
//! are built only by `check-expo.mjs`. `tests/expo_subclass.rs` drives `Counter`.

mod rexc;
pub use rexc::*;
