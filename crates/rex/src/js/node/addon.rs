//! The add-on's exports: one property per registered Rust module, plus `__rexHost` (stats and the listener error
//! reporter). `loadRexRustLibrary` in `@improvelabs/rex` installs the modules in `globalThis.expo.modules`, where the
//! generated `<Module>.gen.ts` reads them.
use super::call::{ok, reference, string, take_exception, type_of, undefined};
use super::functions::member_function;
use super::registry::seal;
use super::scope::Scope;
use super::table::define;
use napi_sys::{self as sys, napi_env, napi_value, ValueType};
use std::sync::OnceLock;

/// Build a Rex add-on's exports from the registered modules. Register them first (`rex::js::register`, as a link
/// crate's `start` does). Call from `napi_register_module_v1`:
///
/// ```ignore
/// #[no_mangle]
/// pub unsafe extern "C" fn napi_register_module_v1(env: rex::js::node::napi_env, exports: rex::js::node::napi_value)
///     -> rex::js::node::napi_value {
///     start();
///     rex::js::node::export(env, exports)
/// }
/// ```
///
/// # Safety
/// Call on the JavaScript thread of `env`, with the exports object Node-API passed in.
pub unsafe fn export(env: napi_env, exports: napi_value) -> napi_value {
    static SYMBOLS: OnceLock<()> = OnceLock::new();
    // Node-API's functions live in the host process (bun or node). Keep the handle for the life of the process.
    SYMBOLS.get_or_init(|| std::mem::forget(sys::setup()));
    let Some(scope) = Scope::attach(env) else {
        super::call::throw(env, "ERR_REX_NO_HOST", "could not attach Rex to this environment");
        return std::ptr::null_mut();
    };
    for module in seal() {
        let Some(object) = scope.module(module) else {
            super::call::throw(env, "ERR_REX_JS", &format!("could not create Rust module '{}'", module.name()));
            return std::ptr::null_mut();
        };
        if !define(env, exports, string(env, module.name()), object) {
            return std::ptr::null_mut();
        }
    }
    let mut host = std::ptr::null_mut();
    if !ok(sys::napi_create_object(env, &mut host)) {
        return std::ptr::null_mut();
    }
    let functions = [("stats", stats as Callback), ("onListenerError", on_listener_error as Callback)];
    for (name, callback) in functions {
        let Some(function) = member_function(env, name, 0, Some(callback), std::ptr::null_mut()) else {
            return std::ptr::null_mut();
        };
        define(env, host, string(env, name), function);
    }
    define(env, exports, string(env, "__rexHost"), host);
    exports
}

type Callback = unsafe extern "C" fn(napi_env, sys::napi_callback_info) -> napi_value;

fn number(env: napi_env, value: f64) -> napi_value {
    let mut result = std::ptr::null_mut();
    unsafe { sys::napi_create_double(env, value, &mut result) };
    result
}

/// `{ pending, listeners, objects, reports }`: what the scope holds, for tests.
unsafe extern "C" fn stats(env: napi_env, _: sys::napi_callback_info) -> napi_value {
    let mut result = std::ptr::null_mut();
    sys::napi_create_object(env, &mut result);
    if let Some(scope) = Scope::get(env) {
        let values = [
            ("pending", scope.promises.borrow().len() as f64),
            ("listeners", scope.listeners.borrow().len() as f64),
            ("objects", scope.wrappers.borrow().len() as f64),
            ("reports", scope.reports.get() as f64),
        ];
        for (name, value) in values {
            define(env, result, string(env, name), number(env, value));
        }
    }
    result
}

/// `onListenerError(fn | undefined)`: receive exceptions thrown by listeners Rust calls. Without one they are uncaught.
unsafe extern "C" fn on_listener_error(env: napi_env, info: sys::napi_callback_info) -> napi_value {
    let mut argument = [std::ptr::null_mut(); 1];
    let mut count = 1;
    sys::napi_get_cb_info(env, info, &mut count, argument.as_mut_ptr(), std::ptr::null_mut(), std::ptr::null_mut());
    let Some(scope) = Scope::get(env) else { return undefined(env) };
    if let Some(previous) = scope.reporter.take() {
        scope.release(previous);
    }
    if count > 0 && type_of(env, argument[0]) == Some(ValueType::napi_function) {
        scope.reporter.set(reference(env, argument[0], 1));
    }
    take_exception(env);
    undefined(env)
}
