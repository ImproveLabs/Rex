//! Unified wasm export for JavaScript calls into Rex (platform or Rust modules).

use crate::web::interop::platform_invoke;
use crate::Result;

#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_invoke(
    module: &str,
    member: &str,
    args: &[u8],
) -> std::result::Result<Vec<u8>, JsValue> {
    web_invoke(module, member, args).map_err(super::js_error::error_to_js)
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_invoke_async(module: &str, member: &str, args: &[u8]) -> js_sys::Promise {
    let module = module.to_string();
    let member = member.to_string();
    let args = args.to_vec();
    wasm_bindgen_futures::future_to_promise(async move {
        match web_invoke_async(&module, &member, &args).await {
            Ok(bytes) => Ok(js_sys::Uint8Array::from(bytes.as_slice()).into()),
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
pub fn rex_web_deliver_rust_event(module: &str, event: &str, payload: &[u8]) {
    super::events::deliver_rust_event_bytes(module, event, payload);
}

pub fn web_invoke(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>> {
    #[cfg(feature = "js")]
    if crate::web::buffer_module::find_buffer_module(module).is_some() {
        return crate::web::buffer_module::invoke_buffer_module(module, member, args);
    }
    platform_invoke(module, member, args)
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn web_invoke_async(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>> {
    #[cfg(feature = "js")]
    if crate::web::buffer_module::find_buffer_module(module).is_some() {
        // Async pure-Rust members are not on the buffer table yet; fall through to platform.
        let _ = (module, member, args);
    }
    crate::web::interop::platform_invoke_async(module, member, args).await
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn web_invoke_async_inner(module: &str, member: &str, args: &[u8]) -> js_sys::Promise {
    rex_web_invoke_async(module, member, args)
}