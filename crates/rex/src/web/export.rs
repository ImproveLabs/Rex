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
    web_invoke(module, member, args)
        .map_err(|error| JsValue::from_str(&format!("{}: {}", error.code, error.message)))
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
            Err(error) => Err(JsValue::from_str(&format!("{}: {}", error.code, error.message))),
        }
    })
}

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
pub fn rex_web_retain_closure(callback: &js_sys::Function) -> u32 {
    let id = crate::web::closures::retain_js_function(callback);
    id.min(u32::MAX as u64) as u32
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