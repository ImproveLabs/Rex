use rexc::js::{self, Member, Module, ToJs};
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

unsafe extern "C" fn ready(api: *const js::Api, raw: *mut c_void) -> *const c_void {
    js::invoke(api, raw, |call| {
        let value: u32 = call.argument(0, "value")?;
        call.spawn(async move { Ok(value + 1) })
    })
}
extern "C" fn hash() -> u64 {
    1
}
static DESCRIPTOR: Module = Module::new(
    "Manual",
    hash,
    &[unsafe { Member::new("add", 2, add) }, unsafe { Member::new("ready", 1, ready) }.asynchronous()],
);

#[no_mangle]
pub extern "C" fn register_fixture() -> bool {
    crate::lifetimes::mark_thread();
    js::register(&[&DESCRIPTOR, &DESCRIPTOR])
        .is_err_and(|e| e.code == "ERR_REXC_DUPLICATE" && e.message.contains("Manual"))
        && js::register(&[
            &DESCRIPTOR,
            &rexc_counter::RustCounter::REXC_JS,
            &crate::bench::Bench::REXC_JS,
            &crate::downloads::Downloads::REXC_JS,
            &crate::lifetimes::Life::REXC_JS,
            &crate::throughput::Throughput::REXC_JS,
            &crate::round_trips::RoundTrips::REXC_JS,
        ])
        .is_ok()
        && js::register(&[&DESCRIPTOR]).is_err()
}
