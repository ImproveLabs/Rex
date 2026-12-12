//! The Rust side of the Expo app spike. The app links this static library; the harness module
//! (`module/ios/Harness.swift`) calls these functions for the JavaScript driver (`app/App.js`), and
//! the app delegate calls `rex_spike_early` before React Native starts. The app's Rex modules are
//! declared in `declared.rs`, whose Swift Specs `rex-codegen generate` writes into `module/ios/Rex`.
#![allow(clippy::missing_safety_doc)]

mod c_strings;
mod declared;
pub use declared::*;
mod listeners;
mod spike_calls;

pub use c_strings::rex_spike_free;
pub use listeners::{rex_spike_received, rex_spike_subscribe, rex_spike_unsubscribe};
pub use spike_calls::{rex_spike_bench, rex_spike_call, rex_spike_early};
