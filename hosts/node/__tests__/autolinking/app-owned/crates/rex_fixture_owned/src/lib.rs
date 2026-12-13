//! App-owned native library: loads Rex modules through the generated link rlib.
use std::ffi::c_void;

/// RexLink (Apple) and the Android Kotlin bridge call this after `System.loadLibrary`.
#[no_mangle]
pub extern "C" fn rex_link_start() -> bool {
    rex_autolink::start()
}

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_dev_improve_rex_link_RexLink_nativeStart(
    _env: *mut c_void,
    _class: *mut c_void,
) -> u8 {
    rex_autolink::start() as u8
}

/// The app's own entry point (Rex still expects RexLink to load this library).
#[cfg(target_os = "android")]
#[no_mangle]
pub unsafe extern "system" fn JNI_OnLoad(_vm: *mut c_void, _reserved: *mut c_void) -> i32 {
    let _ = rex_autolink::start();
    0x0001_0006
}