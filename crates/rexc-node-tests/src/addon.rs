//! The add-on entry point: register the fixture's modules once per process, then export them to each environment
//! (the main thread and every worker).
use ::rexc::js::node::{export, napi_env, napi_value};
use std::sync::OnceLock;

/// # Safety
/// Called by Node-API when Bun or Node loads the library.
#[no_mangle]
pub unsafe extern "C" fn napi_register_module_v1(env: napi_env, exports: napi_value) -> napi_value {
    static REGISTERED: OnceLock<bool> = OnceLock::new();
    if !*REGISTERED.get_or_init(|| crate::registration::register_fixture()) {
        eprintln!("rexc-node-tests: registering the fixture failed");
    }
    export(env, exports)
}
