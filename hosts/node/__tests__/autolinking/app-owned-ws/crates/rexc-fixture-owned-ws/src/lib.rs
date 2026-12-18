//! App-owned native library inside a Cargo workspace: loads Rexc modules through the generated link rlib.
use std::ffi::c_void;

/// RexcLink (Apple) and the Android Kotlin bridge call this after `System.loadLibrary`.
#[no_mangle]
pub extern "C" fn rexc_link_start() -> bool {
    rexc_autolink::start()
}

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_dev_improve_rexc_link_RexcLink_nativeStart(
    _env: *mut c_void,
    _class: *mut c_void,
) -> u8 {
    rexc_autolink::start() as u8
}

/// App-owned JNI entry (dev.rexcfixture.app.OwnerNative.version).
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_dev_rexcfixture_app_OwnerNative_version(
    _env: *mut c_void,
    _class: *mut c_void,
) -> i32 {
    if rexc_fixture_shared::marker() == "shared" {
        1
    } else {
        0
    }
}

/// Runs Rexc autolinking before RexcLink.nativeStart; later start() calls are idempotent.
#[cfg(target_os = "android")]
#[no_mangle]
pub unsafe extern "system" fn JNI_OnLoad(_vm: *mut c_void, _reserved: *mut c_void) -> i32 {
    if !rexc_autolink::start() {
        return -1;
    }
    0x0001_0006
}