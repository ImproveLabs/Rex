//! Closure and callback handles shared between JavaScript and wasm.

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

type BoxHandler = Box<dyn Fn(&[u8]) + Send + Sync>;

fn handlers() -> &'static Mutex<HashMap<u64, BoxHandler>> {
    static STORE: OnceLock<Mutex<HashMap<u64, BoxHandler>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn next_id() -> u64 {
    static NEXT: OnceLock<Mutex<u64>> = OnceLock::new();
    let mut next = NEXT.get_or_init(|| Mutex::new(0)).lock().expect("closure id");
    *next += 1;
    *next
}

pub fn register_listener(handler: BoxHandler) -> u64 {
    let id = next_id();
    handlers().lock().expect("handlers").insert(id, handler);
    id
}

pub fn unregister_listener(id: u64) {
    handlers().lock().expect("handlers").remove(&id);
}

pub(crate) fn dispatch_listener(id: u64, bytes: &[u8]) {
    if let Some(handler) = handlers().lock().expect("handlers").get(&id) {
        handler(bytes);
    }
}

/// Registers a JavaScript function and returns a handle for the wire codec.
#[cfg(target_arch = "wasm32")]
pub fn retain_js_function(callback: &js_sys::Function) -> u64 {
    let function = callback.clone();
    register_listener(Box::new(move |bytes| {
        let array = js_sys::Uint8Array::new_with_length(bytes.len() as u32);
        array.copy_from(bytes);
        let _ = function.call1(&wasm_bindgen::JsValue::NULL, &array.into());
    }))
}
