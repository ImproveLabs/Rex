//! Module events from Rust to JavaScript listeners (`addListener`).

use crate::Result;

#[cfg(target_arch = "wasm32")]
use super::interop::{deliver_event_to_js, rust_observer_delta};
#[cfg(target_arch = "wasm32")]
use super::JsArg;

/// Notifies JavaScript `addListener` and Rust `on_<event>` subscribers (web host delivers both).
#[cfg(target_arch = "wasm32")]
pub fn emit<P: JsArg>(module: &str, event: &str, payload: P) {
    deliver_event_to_js(module, event, &payload.into_js());
}

#[cfg(not(target_arch = "wasm32"))]
pub fn emit<P>(_module: &str, _event: &str, _payload: P) {}

#[cfg(target_arch = "wasm32")]
pub fn emit_bytes(module: &str, event: &str, payload: &[u8]) {
    let _ = (module, event, payload);
}

#[cfg(not(target_arch = "wasm32"))]
pub fn emit_bytes(module: &str, event: &str, payload: &[u8]) {
    let _ = (module, event, payload);
}

#[cfg(target_arch = "wasm32")]
mod rust_listeners {
    use std::collections::HashMap;
    use std::sync::{Mutex, OnceLock};

    fn table() -> &'static Mutex<HashMap<(String, String), Vec<u64>>> {
        static STORE: OnceLock<Mutex<HashMap<(String, String), Vec<u64>>>> = OnceLock::new();
        STORE.get_or_init(|| Mutex::new(HashMap::new()))
    }

    pub fn add(module: &str, event: &str, id: u64) {
        table()
            .lock()
            .expect("rust listeners")
            .entry((module.to_string(), event.to_string()))
            .or_default()
            .push(id);
    }

    pub fn remove(module: &str, event: &str, id: u64) {
        let mut store = table().lock().expect("rust listeners");
        let key = (module.to_string(), event.to_string());
        if let Some(list) = store.get_mut(&key) {
            list.retain(|&entry| entry != id);
            if list.is_empty() {
                store.remove(&key);
            }
        }
    }

    pub fn dispatch(module: &str, event: &str, payload: &wasm_bindgen::JsValue) {
        let list = table()
            .lock()
            .expect("rust listeners")
            .get(&(module.to_string(), event.to_string()))
            .cloned();
        if let Some(ids) = list {
            for id in ids {
                super::super::closures::dispatch_listener(id, payload);
            }
        }
    }
}

#[cfg(target_arch = "wasm32")]
pub(crate) fn dispatch_rust_listeners(module: &str, event: &str, payload: &wasm_bindgen::JsValue) {
    rust_listeners::dispatch(module, event, payload);
}

/// Delivers an event payload to Rust `on_<event>` subscribers only (JavaScript listeners run in the host first).
#[cfg(target_arch = "wasm32")]
pub fn deliver_rust_event_js(module: &str, event: &str, payload: &wasm_bindgen::JsValue) {
    dispatch_rust_listeners(module, event, payload);
}

/// Rust subscription used by generated `on_<event>` on web.
#[cfg(target_arch = "wasm32")]
pub fn subscribe<T, F>(module: &str, event: &str, handler: F) -> Result<super::Subscription>
where
    T: JsArg + Send + 'static,
    F: Fn(Result<T>) + Send + Sync + 'static,
{
    let module = module.to_string();
    let event = event.to_string();
    let id = super::closures::register_listener(Box::new(move |value| {
        handler(T::from_js(value));
    }));
    rust_listeners::add(&module, &event, id);
    rust_observer_delta(&module, &event, 1);
    let module_for_remove = module.clone();
    let event_for_remove = event.clone();
    Ok(super::Subscription::from_fn(move || {
        rust_listeners::remove(&module_for_remove, &event_for_remove, id);
        super::closures::unregister_listener(id);
        rust_observer_delta(&module_for_remove, &event_for_remove, -1);
    }))
}

#[cfg(not(target_arch = "wasm32"))]
pub fn subscribe<T, F>(_module: &str, _event: &str, _handler: F) -> Result<super::Subscription>
where
    F: Fn(Result<T>) + Send + Sync + 'static,
{
    Err(crate::Error::new(
        "ERR_REXC_UNSUPPORTED_PLATFORM",
        "web events are only available on wasm32",
    ))
}