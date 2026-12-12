//! Declarations other crates use: only this crate writes their Kotlin and codec.

/// Where a window sits.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Placement {
    pub x: f64,
    pub y: f64,
    /// What it is attached to.
    pub anchor: Anchor,
}

/// What a placement is attached to.
#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Anchor {
    Room,
    Window(i32),
    Hand { left: bool, offset: f64 },
}
