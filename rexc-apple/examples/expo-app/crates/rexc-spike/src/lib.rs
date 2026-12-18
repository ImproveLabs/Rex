//! The Rust side of the Expo app spike. The app links this static library; the harness module
//! (`module/ios/Harness.swift`) calls these functions for the JavaScript driver (`app/App.js`), and
//! the app delegate calls `rexc_spike_early` before React Native starts. The app's Rexc modules are
//! declared in `rexc.rs`, whose Swift Specs `rexc-codegen generate` writes into `module/ios/Rexc`.
#![allow(clippy::missing_safety_doc)]

mod c_strings;
mod rexc;
pub use rexc::*;
mod listeners;
mod spike_calls;

pub use c_strings::rexc_spike_free;
pub use listeners::{rexc_spike_received, rexc_spike_subscribe, rexc_spike_unsubscribe};
pub use spike_calls::{rexc_spike_bench, rexc_spike_call, rexc_spike_early};
