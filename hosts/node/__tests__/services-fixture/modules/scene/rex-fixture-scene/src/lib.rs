//! The scene: it declares the `Greeting` service and calls it, and `rex-fixture-frame`, which depends on this crate,
//! provides it.

mod greeting;
mod rex;
mod started;

pub use greeting::*;
pub use rex::*;
pub use started::*;
