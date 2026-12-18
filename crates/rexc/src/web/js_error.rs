//! Preserve JavaScript `Error` `.code` across the wasm boundary.

#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

#[cfg(target_arch = "wasm32")]
pub(crate) fn error_from_js(value: JsValue) -> crate::Error {
    if let Some(object) = value.dyn_ref::<js_sys::Object>() {
        let code = js_sys::Reflect::get(object, &JsValue::from_str("code"))
            .ok()
            .and_then(|v| v.as_string())
            .filter(|c| !c.is_empty())
            .unwrap_or_else(|| "ERR_REXC_WEB".to_string());
        let message = js_sys::Reflect::get(object, &JsValue::from_str("message"))
            .ok()
            .and_then(|v| v.as_string())
            .unwrap_or_else(|| format!("{value:?}"));
        return crate::Error::new(code, message);
    }
    crate::Error::new("ERR_REXC_WEB", format!("{value:?}"))
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn error_to_js(error: crate::Error) -> JsValue {
    let object = js_sys::Object::new();
    let _ = js_sys::Reflect::set(&object, &JsValue::from_str("name"), &JsValue::from_str("Error"));
    let _ = js_sys::Reflect::set(&object, &JsValue::from_str("message"), &JsValue::from_str(&error.message));
    let _ = js_sys::Reflect::set(&object, &JsValue::from_str("code"), &JsValue::from_str(&error.code));
    object.into()
}