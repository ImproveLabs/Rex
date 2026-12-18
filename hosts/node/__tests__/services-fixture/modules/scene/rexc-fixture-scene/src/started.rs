use std::sync::Mutex;

static STARTED: Mutex<Vec<&'static str>> = Mutex::new(Vec::new());

/// Notes that a start hook ran.
pub fn record(hook: &'static str) {
    STARTED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push(hook);
}

/// The start hooks that ran, in order.
pub fn started() -> Vec<&'static str> {
    STARTED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
}

/// Runs after the services are installed, so it may already call one; and before frame's hook, which depends on this
/// crate, though `frame` sorts first.
#[rexc::start]
pub fn start() {
    let installed = rexc::try_service::<dyn crate::Greeting>().is_ok();
    record(if installed { "scene" } else { "scene without its greeting" });
}

/// Skipped where the process has no host: the Bun and Node add-on, an Android process with no `RexcHost`.
#[rexc::start(host)]
pub fn start_with_host() {
    record("scene with a host");
}
