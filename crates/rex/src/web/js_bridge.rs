//! Rust modules registered for web when the `js` feature is enabled.

#[cfg(feature = "js")]
use std::sync::Mutex;

#[cfg(feature = "js")]
static JS_MODULES: Mutex<Vec<&'static crate::js::Module>> = Mutex::new(Vec::new());

#[cfg(feature = "js")]
pub fn wasm_register_local(modules: &[&'static crate::js::Module]) {
    let mut store = JS_MODULES.lock().expect("wasm module registry");
    for module in modules {
        if store.iter().any(|m| m.name() == module.name()) {
            continue;
        }
        store.push(module);
    }
}

#[cfg(feature = "js")]
pub fn find_js_module(name: &str) -> Option<&'static crate::js::Module> {
    let store = JS_MODULES.lock().ok()?;
    store.iter().copied().find(|m| m.name() == name)
}
