//! Module events from Rust to JavaScript listeners (`addListener`).

use crate::codec::{Decode, Encode, Reader, Writer};
use crate::Result;

#[cfg(target_arch = "wasm32")]
use super::interop::{deliver_event_to_js, rust_observer_delta};

/// Notifies every JavaScript `addListener` for `module`.`event`.
pub fn emit<P: Encode>(module: &str, event: &str, payload: P) {
    let mut writer = Writer::new();
    payload.encode(&mut writer);
    emit_bytes(module, event, writer.bytes());
}

pub fn emit_bytes(module: &str, event: &str, payload: &[u8]) {
    #[cfg(target_arch = "wasm32")]
    {
        deliver_event_to_js(module, event, payload);
        dispatch_rust_listeners(module, event, payload);
    }
    #[cfg(not(target_arch = "wasm32"))]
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

    pub fn dispatch(module: &str, event: &str, payload: &[u8]) {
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
pub(crate) fn dispatch_rust_listeners(module: &str, event: &str, payload: &[u8]) {
    rust_listeners::dispatch(module, event, payload);
}

/// Delivers an event payload to Rust `on_<event>` subscribers only (JavaScript already handled the event).
#[cfg(target_arch = "wasm32")]
pub fn deliver_rust_event_bytes(module: &str, event: &str, payload: &[u8]) {
    dispatch_rust_listeners(module, event, payload);
}

/// Rust subscription used by generated `on_<event>` on web.
pub fn subscribe<T, F>(module: &str, event: &str, handler: F) -> Result<super::Subscription>
where
    T: Decode + Send + 'static,
    F: Fn(Result<T>) + Send + Sync + 'static,
{
    #[cfg(target_arch = "wasm32")]
    {
        let module = module.to_string();
        let event = event.to_string();
        let id = super::closures::register_listener(Box::new(move |bytes| {
            handler(T::decode(&mut Reader::new(bytes)));
        }));
        rust_listeners::add(&module, &event, id);
        rust_observer_delta(&module, &event, 1);
        let module_for_remove = module.clone();
        let event_for_remove = event.clone();
        return Ok(super::Subscription::from_fn(move || {
            rust_listeners::remove(&module_for_remove, &event_for_remove, id);
            super::closures::unregister_listener(id);
            rust_observer_delta(&module_for_remove, &event_for_remove, -1);
        }));
    }
    #[cfg(not(target_arch = "wasm32"))]
    Err(crate::Error::new(
        "ERR_REX_UNSUPPORTED_PLATFORM",
        "web events are only available on wasm32",
    ))
}