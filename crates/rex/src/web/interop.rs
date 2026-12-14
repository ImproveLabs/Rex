//! JavaScript imports the link crate registers when instantiating wasm (see hosts/node `src/web`).

#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

/// Calls the web platform implementation for one module member. `args` and the returned bytes use Expo's binary format.
#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = RexWebHost, catch)]
    fn rex_web_platform_invoke(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>, JsValue>;

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_platform_invoke_async(module: &str, member: &str, args: &[u8]) -> js_sys::Promise;

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_deliver_event(module: &str, event: &str, payload: &[u8]);

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_rust_observer(module: &str, event: &str, delta: i32);

    #[wasm_bindgen(js_namespace = RexWebHost, catch)]
    fn rex_web_call_closure_sync(id: u32, args: &[u8]) -> Result<Vec<u8>, JsValue>;

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_call_closure_async(id: u32, args: &[u8]) -> js_sys::Promise;

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_host_retain_closure(callback: &js_sys::Function) -> u32;

    #[wasm_bindgen(js_namespace = RexWebHost)]
    fn rex_web_host_release_closure(id: u32);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn platform_invoke(module: &str, member: &str, args: &[u8]) -> crate::Result<Vec<u8>> {
    rex_web_platform_invoke(module, member, args).map_err(super::js_error::error_from_js)
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn deliver_event_to_js(module: &str, event: &str, payload: &[u8]) {
    rex_web_deliver_event(module, event, payload);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn rust_observer_delta(module: &str, event: &str, delta: i32) {
    rex_web_rust_observer(module, event, delta);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn call_js_closure_sync(id: u64, args: &[u8]) -> crate::Result<Vec<u8>> {
    if id > u32::MAX as u64 {
        return Err(crate::Error::new("ERR_REX_ARGUMENT", "closure id out of range for web"));
    }
    rex_web_call_closure_sync(id as u32, args).map_err(super::js_error::error_from_js)
}

pub(crate) async fn call_js_closure_async(id: u64, args: &[u8]) -> crate::Result<Vec<u8>> {
    if id > u32::MAX as u64 {
        return Err(crate::Error::new("ERR_REX_ARGUMENT", "closure id out of range for web"));
    }
    use wasm_bindgen_futures::JsFuture;
    let value = JsFuture::from(rex_web_call_closure_async(id as u32, args))
        .await
        .map_err(super::js_error::error_from_js)?;
    Ok(js_sys::Uint8Array::from(value).to_vec())
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn platform_invoke_async(module: &str, member: &str, args: &[u8]) -> crate::Result<Vec<u8>> {
    use wasm_bindgen_futures::JsFuture;
    let value = JsFuture::from(rex_web_platform_invoke_async(module, member, args))
        .await
        .map_err(super::js_error::error_from_js)?;
    Ok(js_sys::Uint8Array::from(value).to_vec())
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn retain_js_closure(callback: &js_sys::Function) -> u32 {
    rex_web_host_retain_closure(callback)
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn release_js_closure(id: u32) {
    rex_web_host_release_closure(id);
}

#[cfg(not(target_arch = "wasm32"))]
pub fn platform_invoke(_module: &str, _member: &str, _args: &[u8]) -> crate::Result<Vec<u8>> {
    Err(crate::Error::new(
        "ERR_REX_UNSUPPORTED_PLATFORM",
        "the web backend is only available on wasm32",
    ))
}