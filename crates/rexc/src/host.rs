/// Whether the process has a host for platform modules, which a start hook marked `#[rexc::start(host)]` needs: on
/// Android, a `RexcHost` started (and not closed) when it is asked; on Apple platforms and the web, always, since their
/// registry is the process's own. Never with `rexc`'s `mock` feature (the Bun and Node add-on, or a test), where every
/// platform module is a mock.
pub fn has_host() -> bool {
    #[cfg(feature = "mock")]
    return false;
    #[cfg(all(
        not(feature = "mock"),
        not(target_arch = "wasm32"),
        not(all(target_vendor = "apple", not(feature = "jvm")))
    ))]
    return crate::android::host().is_ok();
    #[cfg(all(
        not(feature = "mock"),
        any(target_arch = "wasm32", all(target_vendor = "apple", not(feature = "jvm")))
    ))]
    return true;
}
