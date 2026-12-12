use rex::js::{self, Member, Module, ToJs};
use std::ffi::c_void;

unsafe extern "C" fn add(api: *const js::Api, raw: *mut c_void) -> *const c_void {
    unsafe {
        js::invoke(api, raw, |call| {
            let a: f64 = call.argument(0, "a")?;
            let b: f64 = call.argument(1, "b")?;
            (a + b).to_js(call)
        })
    }
}

static DESCRIPTOR: Module = Module::new("Manual", "test", &[Member::new("add", 2, add)]);

#[no_mangle]
pub extern "C" fn register_fixture() -> bool {
    js::register(&[&DESCRIPTOR, &DESCRIPTOR]).is_err()
        && js::register(&[&DESCRIPTOR]).is_ok()
        && js::register(&[&DESCRIPTOR]).is_err()
}
