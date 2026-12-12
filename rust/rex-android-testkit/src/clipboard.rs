use crate::generated::{Clipboard, RexTest};
use crate::jni::{host, new_string, show, JNIEnv, JString};
use std::ffi::c_void;

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_clipboard(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let host = host(api, h);
    let report = match Clipboard::bind(&host) {
        Ok(clipboard) => format!(
            "{}|{}|{}",
            show(clipboard.write("copied from Rust")),
            show(clipboard.read()),
            show(RexTest::bind(&host).expect("bind").clipboard_text()),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}
