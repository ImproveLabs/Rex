//! The app's Rex modules. `Spike` and `SpikeLegacy` have the same members: one is a plain class, the other subclasses
//! Expo's `Module` with a `definition()`, as existing Expo modules do.

/// A record both hosts pass.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct SpikePoint {
    pub x: f64,
    pub y: f64,
    pub label: String,
    pub tags: Vec<String>,
}

/// A module (no superclass) that the JavaScript driver (App.js) and this library both call. It records which hooks
/// the one shared listener count fired.
#[rex::module(swift = "Spike")]
pub trait Spike {
    fn add(&self, a: i64, b: i64) -> i64;
    fn echo(&self, text: &str) -> String;
    fn round_trip(&self, point: &SpikePoint) -> SpikePoint;
    fn noop(&self);
    /// The identity of this instance, the same whichever host asks.
    #[rex(get)]
    fn instance_id(&self) -> String;
    /// How many times Rex created this module (it must stay 1).
    #[rex(get)]
    fn creations(&self) -> i64;
    #[rex(get)]
    fn hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    /// Sends `pinged` to every listener, in Rust and in JavaScript.
    fn ping(&self, label: &str);
    #[rex(event, observed)]
    fn pinged(payload: SpikePoint);
}

/// `Spike`'s members on a subclass of Expo's `Module`, whose listener hooks are Expo's.
#[rex::module(swift = "SpikeLegacy")]
pub trait SpikeLegacy {
    fn add(&self, a: i64, b: i64) -> i64;
    fn echo(&self, text: &str) -> String;
    fn round_trip(&self, point: &SpikePoint) -> SpikePoint;
    fn noop(&self);
    #[rex(get)]
    fn instance_id(&self) -> String;
    #[rex(get)]
    fn creations(&self) -> i64;
    #[rex(get)]
    fn hooks(&self) -> Vec<String>;
    /// What the `OnStartObserving`/`OnStopObserving` definitions saw.
    #[rex(get)]
    fn definition_hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    fn ping(&self, label: &str);
    #[rex(event)]
    fn pinged(payload: SpikePoint);
}

/// A module JavaScript uses and this library doesn't: its vtable symbol has no reference, so dead stripping drops it.
#[rex::module(swift = "Unbound")]
pub trait Unbound {
    fn triple(&self, value: i64) -> i64;
}
