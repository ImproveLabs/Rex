//! Unified wasm export for JavaScript calls into Rex (platform or Rust modules).

use crate::web::interop::platform_invoke;
use crate::{Error, Result};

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
    if crate::web::js_bridge::find_js_module(module).is_some() {
        return Err(Error::new(
            "ERR_REX_WEB_JS",
            format!("call Rust module {module}.{member} through its wasm-bindgen export"),
        ));
    }
    let _ = args;
    platform_invoke(module, member, args)
}