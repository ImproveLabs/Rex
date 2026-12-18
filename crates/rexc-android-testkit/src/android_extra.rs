use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc_android_mocks as android_extra;
use std::ffi::c_void;

/// `Reaches`: every case of the union `Reach` (a tag, a case of one named value, a case of two) through a parameter
/// and a result.
#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_reaches(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    use crate::generated::{Reach, Reaches};
    let host = host(api, h);
    let report = match Reaches::bind(&host) {
        Ok(reaches) => [
            Reach::Nowhere,
            Reach::Start { online: true },
            Reach::Start { online: false },
            Reach::Span { from: 1, to: 2 },
        ]
        .iter()
        .map(|reach| show(reaches.widen(reach)))
        .collect::<Vec<_>>()
        .join(" "),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_uptime(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    let host = host(api, h);
    let report = match android_extra::Uptime::bind(&host) {
        Ok(uptime) => format!(
            "uptimePositive={}|length={}",
            show(uptime.uptime_millis().map(|ms| ms > 0)),
            show(uptime.length(&android_extra::Offset { dx: 3.0, dy: 4.0 })),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}
