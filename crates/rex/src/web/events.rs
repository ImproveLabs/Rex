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
    deliver_event_to_js(module, event, payload);
    #[cfg(not(target_arch = "wasm32"))]
    let _ = (module, event, payload);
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
        rust_observer_delta(&module, &event, 1);
        return Ok(super::Subscription::from_fn(move || {
            super::closures::unregister_listener(id);
            rust_observer_delta(&module, &event, -1);
        }));
    }
    #[cfg(not(target_arch = "wasm32"))]
    Err(crate::Error::new(
        "ERR_REX_UNSUPPORTED_PLATFORM",
        "web events are only available on wasm32",
    ))
}