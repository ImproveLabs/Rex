/// A module that subclasses Expo's `Module`, as most existing Expo modules do.
#[rexc::module(swift = "Counter")]
pub trait Counter {
    /// Adds `amount`, sends `changed` with the new value and returns it.
    fn increment(&self, amount: i64) -> i64;
    fn value(&self) -> i64;
    /// The listener hooks Expo called (`didStartListening`, `didStopListening`).
    fn hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    /// Whether Expo attached an app context to the instance (`BaseModule.appContext`).
    fn has_app_context(&self) -> bool;
    #[rexc(event)]
    fn changed(payload: i64);
}
