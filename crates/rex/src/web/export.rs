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

pub fn web_invoke(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>> {
    #[cfg(feature = "js")]
    if crate::web::buffer_module::find_buffer_module(module).is_some() {
        return crate::web::buffer_module::invoke_buffer_module(module, member, args);
    }
    platform_invoke(module, member, args)
}