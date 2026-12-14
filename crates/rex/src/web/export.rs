//! Unified wasm export for JavaScript calls into Rex (platform or Rust modules).

use crate::web::interop::platform_invoke_js;
use crate::Result;

#[cfg(target_arch = "wasm32")]
use js_sys::Array;
#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_invoke(
    module: &str,
    member: &str,
    args: JsValue,
) -> std::result::Result<JsValue, JsValue> {
    web_invoke(module, member, args).map_err(super::js_error::error_to_js)
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_invoke_async(module: &str, member: &str, args: JsValue) -> js_sys::Promise {
    let module = module.to_string();
    let member = member.to_string();
    let args = args.clone();
    wasm_bindgen_futures::future_to_promise(async move {
        match web_invoke_async(&module, &member, args).await {
            Ok(value) => Ok(value),
            Err(error) => Err(super::js_error::error_to_js(error)),
        }
    })
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_retain_closure(callback: &js_sys::Function) -> u32 {
    super::interop::retain_js_closure(callback)
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_release_closure(id: u32) {
    super::interop::release_js_closure(id);
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_deliver_rust_event(module: &str, event: &str, payload: JsValue) {
    super::events::deliver_rust_event_js(module, event, &payload);
}

#[cfg(target_arch = "wasm32")]
pub fn web_invoke(module: &str, member: &str, args: JsValue) -> Result<JsValue> {
    #[cfg(feature = "js")]
    if crate::web::buffer_module::find_buffer_module(module).is_some() {
        return crate::web::buffer_module::invoke_buffer_module_js(module, member, args);
    }
    platform_invoke_with_closure_guards(module, member, &args)
}

#[cfg(target_arch = "wasm32")]
fn platform_invoke_with_closure_guards(module: &str, member: &str, args: &JsValue) -> Result<JsValue> {
    let arr = Array::from(args);
    let _guards = super::closures::platform_closure_guards(module, member, &arr)?;
    platform_invoke_js(module, member, args)
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn web_invoke_async(module: &str, member: &str, args: JsValue) -> Result<JsValue> {
    #[cfg(feature = "js")]
    if crate::web::buffer_module::find_buffer_module(module).is_some() {
        return crate::web::buffer_module::invoke_buffer_module_js(module, member, args);
    }
    crate::web::interop::platform_invoke_async_js(module, member, args).await
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn web_invoke_async_inner(module: &str, member: &str, args: JsValue) -> js_sys::Promise {
    rex_web_invoke_async(module, member, args)
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_call_rust_sync_closure(id: u32, args: JsValue) -> JsValue {
    super::closures::call_rust_sync(id, args)
}