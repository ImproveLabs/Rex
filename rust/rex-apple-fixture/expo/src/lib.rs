//! The modules of the Swift fixture that exist only with expo-modules-core (`rex-apple/scripts/check-expo/fixture`):
//! a crate apart from `rex-apple-fixture` because a Spec lands in the Swift sources that implement it, and these
//! are built only by `check-expo.mjs`. `tests/expo_subclass.rs` drives `Counter`.

mod declared;
pub use declared::*;
