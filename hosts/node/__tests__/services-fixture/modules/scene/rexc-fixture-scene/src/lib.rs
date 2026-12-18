//! The scene: it declares the `Greeting` service and calls it, and `rexc-fixture-frame`, which depends on this crate,
//! provides it.

mod greeting;
mod rexc;
mod started;

pub use greeting::*;
pub use rexc::*;
pub use started::*;
