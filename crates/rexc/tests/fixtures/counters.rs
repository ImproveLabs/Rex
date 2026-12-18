/// Where a counter starts.
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Start {
    pub at: i32,
    pub label: String,
}

/// A counter on both platforms.
#[rexc::module(kotlin = "dev.example.CounterModule", swift = "Counter")]
pub trait Counter {
    /// Adds two numbers.
    fn add(&self, a: i32, b: i32) -> i32;
    /// Fails, through the direct convention's error.
    fn fail(&self, code: i32) -> i64;
    fn greet(&self, name: &str) -> String;
    fn reset(&self, start: &Start) -> String;
    #[rexc(get, set)]
    fn count(&self) -> i32;
}

/// A module whose Swift side was built from another declaration.
#[rexc::module(swift = "Drifted")]
pub trait Drifted {
    fn add(&self, a: i32, b: i32) -> i32;
}

/// A module whose Swift side lacks a member.
#[rexc::module(swift = "Missing")]
pub trait Missing {
    fn gone(&self) -> bool;
}
