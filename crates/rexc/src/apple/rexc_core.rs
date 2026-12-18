#[cfg(not(feature = "mock"))]
use std::ffi::c_void;

use super::vtable::{DropFn, EventFn};

#[cfg(not(feature = "mock"))]
extern "C" {
    pub(super) fn rexc_apple_task_cancel(handle: *mut c_void);
    pub(super) fn rexc_apple_task_release(handle: *mut c_void);
    pub(super) fn rexc_apple_event_subscribe(
        instance: *const c_void,
        name: *const u8,
        name_len: usize,
        context: *mut c_void,
        callback: EventFn,
        drop: DropFn,
    ) -> u64;
    pub(super) fn rexc_apple_event_unsubscribe(instance: *const c_void, token: u64);
}

/// With `mock`, nothing links RexcCore: no call reaches Swift, so these never run, and the build references no Swift
/// symbol.
#[cfg(feature = "mock")]
#[allow(clippy::missing_safety_doc)]
mod no_swift {
    use super::{DropFn, EventFn};
    use std::ffi::c_void;

    const MOCKED: &str = "Rexc: a mock build (the `mock` feature) reached the Swift runtime";

    pub unsafe fn rexc_apple_task_cancel(_: *mut c_void) {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rexc_apple_task_release(_: *mut c_void) {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rexc_apple_event_subscribe(
        _: *const c_void,
        _: *const u8,
        _: usize,
        _: *mut c_void,
        _: EventFn,
        _: DropFn,
    ) -> u64 {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rexc_apple_event_unsubscribe(_: *const c_void, _: u64) {
        unreachable!("{MOCKED}")
    }
}
#[cfg(feature = "mock")]
pub(super) use no_swift::*;
