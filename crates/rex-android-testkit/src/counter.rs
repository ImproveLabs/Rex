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

/// Rust calls `Adder.bump_from_rust` and hears `rust_tick`; Kotlin's counts feed the result.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_adderAudience(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    let _ = rex::android::init(api, h);
    match adder_audience() {
        Ok(report) => new_string(env, &report),
        Err(error) => new_string(env, &format!("Err({})", error.code)),
    }
}

fn adder_audience() -> rex::Result<String> {
    use std::sync::atomic::{AtomicI32, Ordering};
    use std::sync::Arc;
    let adder = rex_counter::Adder::try_get()?;
    let heard = Arc::new(AtomicI32::new(-1));
    let slot = heard.clone();
    let _sub = adder.on_rust_tick(move |by| slot.store(by.unwrap(), Ordering::SeqCst))?;
    let sum = adder.bump_from_rust(3)?;
    Ok(format!("bump_from_rust={sum} rust_tick={}", heard.load(Ordering::SeqCst)))
}
