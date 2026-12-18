use crate::{changes, coexistence};
use rexc::android::Host;
use rexc::Result;
use std::ffi::{c_char, c_void, CStr, CString};

// --- JNI, by hand ------------------------------------------------------------------------------

pub(super) type JNIEnv = *const *const *const c_void;
pub(super) type JString = *mut c_void;

pub(super) unsafe fn env_fn(env: JNIEnv, index: usize) -> *const c_void {
    *(*env).add(index)
}

pub(super) unsafe fn new_string(env: JNIEnv, value: &str) -> JString {
    let new_string_utf: unsafe extern "system" fn(JNIEnv, *const c_char) -> JString =
        std::mem::transmute(env_fn(env, 167));
    let value = CString::new(value.replace('\0', "?")).unwrap();
    new_string_utf(env, value.as_ptr())
}

pub(super) unsafe fn get_string(env: JNIEnv, value: JString) -> String {
    let get: unsafe extern "system" fn(JNIEnv, JString, *mut u8) -> *const c_char =
        std::mem::transmute(env_fn(env, 169));
    let release: unsafe extern "system" fn(JNIEnv, JString, *const c_char) = std::mem::transmute(env_fn(env, 170));
    let chars = get(env, value, std::ptr::null_mut());
    let text = CStr::from_ptr(chars).to_string_lossy().into_owned();
    release(env, value, chars);
    text
}

pub(super) fn host(api: i64, host: i64) -> Host {
    unsafe { Host::from_raw(api, host) }.expect("ABI")
}

pub(super) fn show<T: std::fmt::Debug>(result: Result<T>) -> String {
    match result {
        Ok(value) => format!("{:?}", value),
        Err(error) => format!("Err({})", error.code),
    }
}

// --- JNI entry points ----------------------------------------------------------------------------

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_coexistence(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &coexistence::report(env, &host(api, h)))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_changes(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &changes::report(&host(api, h)))
}
