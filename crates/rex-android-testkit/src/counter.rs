use crate::jni::{new_string, show, JNIEnv, JString};
use std::ffi::c_void;

/// `rex_counter::sum()`: the one call site rust/rex-counter compiles for both platforms, here on Kotlin's Adder.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_counterSum(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let _ = rex::android::init(api, h);
    new_string(env, &show(rex_counter::sum()))
}

/// `rex_counter::sum()` with nothing handed over from Kotlin: Rust finds librex-core's table through the loaded
/// library and the host through it (rex::android::host), the way an app's own native library (its JNI_OnLoad, or any
/// function it calls) would. Also reports whether the table found that way is the one Kotlin reports.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_counterSumUnaided(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
) -> JString {
    let found = rex::android::library_api().map(|table| table as *const _ as i64);
    new_string(env, &format!("{} same_table={}", show(rex_counter::sum()), found == Some(api)))
}
