//! JavaScript imports the link crate registers when instantiating wasm (see hosts/node `src/web`).

#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = RexcWebHost, catch)]
    fn rexc_web_platform_invoke(module: &str, member: &str, args: JsValue) -> Result<JsValue, JsValue>;

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_platform_invoke_async(module: &str, member: &str, args: JsValue) -> js_sys::Promise;

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_deliver_event(module: &str, event: &str, payload: JsValue);

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_rust_observer(module: &str, event: &str, delta: i32);

    #[wasm_bindgen(js_namespace = RexcWebHost, catch)]
    fn rexc_web_call_closure_sync(id: u32, args: JsValue) -> Result<JsValue, JsValue>;

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_call_closure_async(id: u32, args: JsValue) -> js_sys::Promise;

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_host_retain_closure(callback: &js_sys::Function) -> u32;

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_host_release_closure(id: u32);

    #[wasm_bindgen(js_namespace = RexcWebHost)]
    fn rexc_web_host_addref_closure(id: u32);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn platform_invoke_js(module: &str, member: &str, args: &JsValue) -> crate::Result<JsValue> {
    rexc_web_platform_invoke(module, member, args.clone()).map_err(super::js_error::error_from_js)
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn platform_invoke(module: &str, member: &str, args: &[u8]) -> crate::Result<Vec<u8>> {
    let _ = (module, member, args);
    Err(crate::Error::new(
        "ERR_REXC_UNSUPPORTED_PLATFORM",
        "platform byte invoke was removed on web; use JsValue invoke",
    ))
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn deliver_event_to_js(module: &str, event: &str, payload: &JsValue) {
    rexc_web_deliver_event(module, event, payload.clone());
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn rust_observer_delta(module: &str, event: &str, delta: i32) {
    rexc_web_rust_observer(module, event, delta);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn call_js_closure_sync(id: u64, args: JsValue) -> crate::Result<JsValue> {
    if id > u32::MAX as u64 {
        return Err(crate::Error::new("ERR_REXC_ARGUMENT", "closure id out of range for web"));
    }
    rexc_web_call_closure_sync(id as u32, args).map_err(super::js_error::error_from_js)
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn call_js_closure_async(id: u64, args: JsValue) -> crate::Result<JsValue> {
    if id > u32::MAX as u64 {
        return Err(crate::Error::new("ERR_REXC_ARGUMENT", "closure id out of range for web"));
    }
    use wasm_bindgen_futures::JsFuture;
    JsFuture::from(rexc_web_call_closure_async(id as u32, args))
        .await
        .map_err(super::js_error::error_from_js)
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn platform_invoke_async_js(
    module: &str,
    member: &str,
    args: JsValue,
) -> crate::Result<JsValue> {
    use wasm_bindgen_futures::JsFuture;
    JsFuture::from(rexc_web_platform_invoke_async(module, member, args))
        .await
        .map_err(super::js_error::error_from_js)
}

#[cfg(target_arch = "wasm32")]
pub(crate) async fn platform_invoke_async(module: &str, member: &str, args: &[u8]) -> crate::Result<Vec<u8>> {
    let _ = (module, member, args);
    Err(crate::Error::new(
        "ERR_REXC_UNSUPPORTED_PLATFORM",
        "platform byte invoke was removed on web; use JsValue invoke",
    ))
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn retain_js_closure(callback: &js_sys::Function) -> u32 {
    rexc_web_host_retain_closure(callback)
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn release_js_closure(id: u32) {
    rexc_web_host_release_closure(id);
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn addref_js_closure(id: u32) {
    rexc_web_host_addref_closure(id);
}

#[cfg(not(target_arch = "wasm32"))]
pub fn platform_invoke(_module: &str, _member: &str, _args: &[u8]) -> crate::Result<Vec<u8>> {
    Err(crate::Error::new(
        "ERR_REXC_UNSUPPORTED_PLATFORM",
        "the web backend is only available on wasm32",
    ))
}