//! The spike module, declared in Rust: rexc-codegen generates its Kotlin Spec, `RexcSpikeSpec`, and its records into
//! `generated/android/kotlin` (`rexc-codegen generate --manifest-path rust/Cargo.toml`), which the Android library compiles.

/// A point in the plane.
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// What `ping` carries.
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Ping {
    pub count: i32,
    pub source: String,
}

/// The Rexc module of the spike app: a class created once by Rexc in `Application.onCreate`, called by Rust before any
/// React host exists and then by every React host.
#[rexc::module(kotlin = "dev.rexcspike.module.RexcSpikeModule")]
pub trait RexcSpike {
    fn add(&self, a: i32, b: i32) -> i32;
    fn greet(&self, name: &str) -> String;
    fn centroid(&self, points: &[Point]) -> Point;
    /// State set from one side and read from the other: identity of the instance.
    #[rexc(get, set)]
    fn note(&self) -> String;
    #[rexc(get)]
    fn construction_count(&self) -> i32;
    fn identity(&self) -> i32;
    /// `androidContext` and `currentActivity`, from whatever context this instance is bound to.
    fn environment(&self) -> String;
    #[rexc(name = "emitPing")]
    fn send_ping(&self, count: i32, source: &str);
    #[rexc(name = "emitPulse")]
    fn send_pulse(&self, n: i32);
    fn pulse_observers(&self) -> String;
    fn apply(&self, value: i32, transform: &rexc::Closure<(i32,), i32>) -> i32;
    /// Kept for the Kotlin-to-Rust closure benchmark.
    fn install_int_handler(&self, handler: &rexc::Closure<(i32,), i32>);
    #[rexc(event, observed)]
    fn ping(payload: Ping);
    /// Only for the listener-count orders: nothing else subscribes to it.
    #[rexc(event, observed)]
    fn pulse(payload: i32);
    /// The tests' channel to every JavaScript runtime: each acts only on commands addressed to it.
    #[rexc(event)]
    fn command(payload: String);
}
