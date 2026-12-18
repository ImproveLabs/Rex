use crate::jni::{get_string, host, JNIEnv, JString};
use std::ffi::c_void;

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_loaded(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    name: JString,
) -> u8 {
    let name = get_string(env, name);
    host(api, h).is_library_loaded(&name) as u8
}
