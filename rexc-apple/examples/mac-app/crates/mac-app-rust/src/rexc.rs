//! The modules of the Mac example's library target (`Sources/MacAppModules`).

/// The payload of `Counter::ticked`.
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Tick {
    pub value: i64,
    pub label: String,
}

/// A counter Rust and Swift share.
#[rexc::module(swift = "Counter")]
pub trait Counter {
    /// Adds `amount` and returns the new value, sending `ticked`.
    fn increment(&self, amount: i64) -> i64;
    fn current(&self) -> i64;
    fn describe(&self, prefix: &str) -> String;
    /// Waits `delay_ms` milliseconds, then describes the count.
    async fn settle(&self, delay_ms: i64) -> String;
    #[rexc(event)]
    fn ticked(payload: Tick);
}

/// A module Rust's code never uses: the release link with dead stripping drops its vtable symbol
/// (`rexc_apple_Unused_vtable`).
#[rexc::module(swift = "Unused")]
pub trait Unused {
    fn ping(&self) -> i64;
}
