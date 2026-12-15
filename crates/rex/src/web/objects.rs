//! `#[rex::object]` handles for wasm web (`Symbol.dispose` on the TypeScript side).

use crate::{Decode, Encode, Error, Reader, Result, Writer};
use std::any::Any;
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

#[cfg(feature = "js")]
use crate::js::Object;

struct Entry {
    disposed: bool,
    value: Arc<dyn Any + Send + Sync>,
}

fn store() -> &'static Mutex<HashMap<(String, u32), Entry>> {
    static STORE: OnceLock<Mutex<HashMap<(String, u32), Entry>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn next_handle() -> u32 {
    static NEXT: OnceLock<Mutex<u32>> = OnceLock::new();
    let mut next = NEXT.get_or_init(|| Mutex::new(1)).lock().expect("object handle");
    let handle = *next;
    *next = next.saturating_add(1);
    handle
}

/// Keeps an owned object and returns a handle for the Expo codec and JavaScript wrappers.
#[cfg(feature = "js")]
pub fn adopt<T: Object + Send + Sync + 'static>(value: T) -> u32 {
    adopt_arc(Arc::new(value))
}

#[cfg(feature = "js")]
pub fn adopt_arc<T: Object + Send + Sync + 'static>(value: Arc<T>) -> u32 {
    let type_name = T::descriptor().name().to_string();
    let handle = next_handle();
  let mut store = store().lock().expect("object store");
    let stored: Arc<dyn Any + Send + Sync> = value;
    store.insert(
        (type_name, handle),
        Entry {
            disposed: false,
            value: stored,
        },
    );
    handle
}

#[cfg(feature = "js")]
pub fn unwrap_arc<T: Object + Send + Sync + 'static>(handle: u32) -> Result<Arc<T>> {
    let type_name = T::descriptor().name();
    let mut store = store().lock().expect("object store");
    let Some(entry) = store.get_mut(&(type_name.to_string(), handle)) else {
        return Err(Error::new(
            "ERR_REX_ARGUMENT",
            format!("no {type_name} handle {handle}"),
        ));
    };
    if entry.disposed {
        return Err(Error::new(
            "ERR_REX_DISPOSED",
            format!("{type_name} handle {handle} was disposed"),
        ));
    }
    let arc = Arc::clone(&entry.value);
    Arc::downcast::<T>(arc).map_err(|_| Error::new("ERR_REX_ARGUMENT", format!("handle {handle} is not a {type_name}")))
}

#[cfg(feature = "js")]
pub fn dispose(type_name: &str, handle: u32) -> Result<()> {
    let mut store = store().lock().expect("object store");
    let Some(entry) = store.get_mut(&(type_name.to_string(), handle)) else {
        return Err(Error::new(
            "ERR_REX_ARGUMENT",
            format!("no {type_name} handle {handle}"),
        ));
    };
    if entry.disposed {
        return Ok(());
    }
    entry.disposed = true;
    store.remove(&(type_name.to_string(), handle));
    Ok(())
}

#[cfg(all(feature = "js", target_arch = "wasm32"))]
#[wasm_bindgen::prelude::wasm_bindgen]
pub fn rex_web_dispose_object(type_name: &str, handle: u32) -> std::result::Result<(), wasm_bindgen::JsValue> {
    dispose(type_name, handle).map_err(super::js_error::error_to_js)
}

#[cfg(feature = "js")]
impl<T: Object + Send + Sync + 'static> Encode for Arc<T> {
    fn encode(&self, writer: &mut Writer) {
        let handle = adopt_arc(Arc::clone(self));
        (handle as i32).encode(writer);
    }
}

#[cfg(feature = "js")]
impl<T: Object + Send + Sync + 'static> Decode for Arc<T> {
    fn decode(reader: &mut Reader<'_>) -> Result<Self> {
        let handle = i32::decode(reader)? as u32;
        unwrap_arc(handle)
    }
}

#[cfg(all(feature = "js", target_arch = "wasm32"))]
impl<T: Object + Send + Sync + 'static> super::JsArg for Arc<T> {
    fn from_js(value: &wasm_bindgen::JsValue) -> Result<Self> {
        let handle = <u32 as super::JsArg>::from_js(value)?;
        unwrap_arc(handle)
    }

    fn to_js_value(&self) -> wasm_bindgen::JsValue {
        super::js_wire::write_i32(adopt_arc(Arc::clone(self)) as i32)
    }
}