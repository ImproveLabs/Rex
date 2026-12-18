use crate::generated::{Clipboard, ClipboardError, RexcTest};
use crate::jni::{host, new_string, show, JNIEnv, JString};
use std::ffi::c_void;

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_clipboard(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let host = host(api, h);
    let report = match Clipboard::bind(&host) {
        Ok(clipboard) => {
            let error = clipboard.entry("café").unwrap_err();
            let sync_fields = error.message == "No clipboard entry named café"
                && matches!(ClipboardError::of(&error), Some(ClipboardError::Missing { name, retry_after_ms: 120 }) if name == "café");
            let error = rexc::block_on(clipboard.entry_later()).unwrap_err();
            let async_fields = matches!(ClipboardError::of(&error), Some(ClipboardError::Busy { message, history }) if message == "Try again" && history == ["a", "b"]);
            format!(
                "{}|{}|{}|{sync_fields}|{async_fields}",
                show(clipboard.write("copied from Rust")),
                show(clipboard.read()),
                show(RexcTest::bind(&host).expect("bind").clipboard_text()),
            )
        }
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}
