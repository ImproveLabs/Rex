//! The modules of the Swift fixture that exist only with expo-modules-core (`rex-apple/scripts/check-expo/fixture`):
//! a crate apart from `rex-apple-fixture` because a Spec lands in the Swift sources that implement it, and these
//! are built only by `check-expo.mjs`. `tests/expo_subclass.rs` drives `Counter`.

/// A module that subclasses Expo's `Module`, as most existing Expo modules do.
#[rex::module(swift = "Counter")]
pub trait Counter {
    /// Adds `amount`, sends `changed` with the new value and returns it.
    fn increment(&self, amount: i64) -> i64;
    fn value(&self) -> i64;
    /// The listener hooks Expo called (`didStartListening`, `didStopListening`).
    fn hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    /// Whether Expo attached an app context to the instance (`BaseModule.appContext`).
    fn has_app_context(&self) -> bool;
    #[rex(event)]
    fn changed(payload: i64);
}
