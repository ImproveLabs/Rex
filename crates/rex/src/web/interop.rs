//! JavaScript imports the link crate registers when instantiating wasm (see hosts/node `src/web`).

#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

/// Calls the web platform implementation for one module member. `args` and the returned bytes use Expo's binary format.
#[cfg(target_arch = "wasm32")]
#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = RexWebHost, catch)]
    fn rex_web_platform_invoke(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>, JsValue>;
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn platform_invoke(module: &str, member: &str, args: &[u8]) -> crate::Result<Vec<u8>> {
    rex_web_platform_invoke(module, member, args).map_err(|error| {
        crate::Error::new(
            "ERR_REX_WEB_PLATFORM",
            format!("web platform call {module}.{member} failed: {error:?}"),
        )
    })
}

#[cfg(not(target_arch = "wasm32"))]
pub fn platform_invoke(_module: &str, _member: &str, _args: &[u8]) -> crate::Result<Vec<u8>> {
    Err(crate::Error::new(
        "ERR_REX_UNSUPPORTED_PLATFORM",
        "the web backend is only available on wasm32",
    ))
}