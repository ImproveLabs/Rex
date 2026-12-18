//! The app's Rexc modules. `Spike` and `SpikeLegacy` have the same members: one is a plain class, the other subclasses
//! Expo's `Module` with a `definition()`, as existing Expo modules do.

/// A record both hosts pass.
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct SpikePoint {
    pub x: f64,
    pub y: f64,
    pub label: String,
    pub tags: Vec<String>,
}

/// A module (no superclass) that the JavaScript driver (App.js) and this library both call. It records which hooks
/// the one shared listener count fired.
#[rexc::module(swift = "Spike")]
pub trait Spike {
    fn add(&self, a: i64, b: i64) -> i64;
    fn echo(&self, text: &str) -> String;
    fn round_trip(&self, point: &SpikePoint) -> SpikePoint;
    fn noop(&self);
    /// The identity of this instance, the same whichever host asks.
    #[rexc(get)]
    fn instance_id(&self) -> String;
    /// How many times Rexc created this module (it must stay 1).
    #[rexc(get)]
    fn creations(&self) -> i64;
    #[rexc(get)]
    fn hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    /// Sends `pinged` to every listener, in Rust and in JavaScript.
    fn ping(&self, label: &str);
    #[rexc(event, observed)]
    fn pinged(payload: SpikePoint);
}

/// `Spike`'s members on a subclass of Expo's `Module`, whose listener hooks are Expo's.
#[rexc::module(swift = "SpikeLegacy")]
pub trait SpikeLegacy {
    fn add(&self, a: i64, b: i64) -> i64;
    fn echo(&self, text: &str) -> String;
    fn round_trip(&self, point: &SpikePoint) -> SpikePoint;
    fn noop(&self);
    #[rexc(get)]
    fn instance_id(&self) -> String;
    #[rexc(get)]
    fn creations(&self) -> i64;
    #[rexc(get)]
    fn hooks(&self) -> Vec<String>;
    /// What the `OnStartObserving`/`OnStopObserving` definitions saw.
    #[rexc(get)]
    fn definition_hooks(&self) -> Vec<String>;
    fn clear_hooks(&self);
    fn ping(&self, label: &str);
    #[rexc(event)]
    fn pinged(payload: SpikePoint);
}

/// A module JavaScript uses and this library doesn't: its vtable symbol has no reference, so dead stripping drops it.
#[rexc::module(swift = "Unbound")]
pub trait Unbound {
    fn triple(&self, value: i64) -> i64;
}
