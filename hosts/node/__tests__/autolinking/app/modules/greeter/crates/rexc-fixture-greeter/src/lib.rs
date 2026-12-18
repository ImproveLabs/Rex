mod rexc;
pub use rexc::*;

use std::sync::atomic::{AtomicBool, Ordering};

static STARTED: AtomicBool = AtomicBool::new(false);

/// The start hook: the app's Rust library calls it once at load, after it registers the modules.
#[rexc::start]
pub fn start() {
    STARTED.store(true, Ordering::SeqCst);
}

/// Whether the start hook ran.
pub fn started() -> bool {
    STARTED.load(Ordering::SeqCst)
}
