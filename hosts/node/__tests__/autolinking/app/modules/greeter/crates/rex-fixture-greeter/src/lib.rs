mod rex;
pub use rex::*;

use std::sync::atomic::{AtomicBool, Ordering};

static STARTED: AtomicBool = AtomicBool::new(false);

/// The start hook (the `start` of expo-module.config.json's `"rex"` key): the app's Rust library calls it once at load.
pub fn start() {
    STARTED.store(true, Ordering::SeqCst);
}

/// Whether the start hook ran.
pub fn started() -> bool {
    STARTED.load(Ordering::SeqCst)
}
