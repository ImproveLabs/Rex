use rexc::android::Host;
use rexc::Result;
use std::ffi::{c_char, c_void, CStr, CString};

pub(super) type JNIEnv = *const *const *const c_void;
pub(super) type JString = *mut c_void;

unsafe fn env_fn(env: JNIEnv, index: usize) -> *const c_void {
    *(*env).add(index)
}

pub(super) unsafe fn new_string(env: JNIEnv, value: &str) -> JString {
    let f: unsafe extern "system" fn(JNIEnv, *const c_char) -> JString = std::mem::transmute(env_fn(env, 167));
    let value = CString::new(value.replace('\0', "?")).unwrap();
    f(env, value.as_ptr())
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
    unsafe { Host::from_raw(api, host) }.expect("Rexc C ABI")
}

pub(super) fn show<T: std::fmt::Debug>(result: Result<T>) -> String {
    match result {
        Ok(value) => format!("{value:?}"),
        Err(error) => format!("Err({})", error.code),
    }
}

macro_rules! jni {
    ($name:ident ($env:ident $(, $arg:ident : $ty:ty)*) -> JString $body:block) => {
        #[no_mangle]
        pub unsafe extern "system" fn $name($env: JNIEnv, _class: *mut c_void $(, $arg: $ty)*) -> JString {
            let text: String = $body;
            new_string($env, &text)
        }
    };
}

pub(super) use jni;
