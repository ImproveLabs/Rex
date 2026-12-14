//! Binary Expo-format dispatch for `#[rex::module] impl` modules on wasm (no JSI).

use crate::{Error, Result};
use std::panic::{catch_unwind, AssertUnwindSafe};

pub type BufferInvoke = fn(&[u8]) -> Result<Vec<u8>>;

#[cfg(target_arch = "wasm32")]
pub type BufferJsInvoke = fn(wasm_bindgen::JsValue) -> Result<wasm_bindgen::JsValue>;

#[derive(Clone, Copy)]
pub struct BufferMember {
    pub name: &'static str,
    pub invoke: BufferInvoke,
    #[cfg(target_arch = "wasm32")]
    pub invoke_js: BufferJsInvoke,
}

#[derive(Clone, Copy)]
pub struct BufferModule {
    pub name: &'static str,
    pub members: &'static [BufferMember],
}

impl BufferModule {
    pub const fn new(name: &'static str, members: &'static [BufferMember]) -> Self {
        Self { name, members }
    }

    #[cfg(target_arch = "wasm32")]
    pub fn invoke_js(&self, member: &str, args: wasm_bindgen::JsValue) -> Result<wasm_bindgen::JsValue> {
        let entry = self
            .members
            .iter()
            .find(|m| m.name == member)
            .ok_or_else(|| {
                Error::new(
                    "ERR_REX_NO_MEMBER",
                    format!(
                        "Rust module '{}' has no web member '{member}'",
                        self.name
                    ),
                )
            })?;
        match catch_unwind(AssertUnwindSafe(|| (entry.invoke_js)(args))) {
            Ok(result) => result,
            Err(payload) => {
                let message = crate::panic_message(&*payload);
                if let Err(second) = catch_unwind(AssertUnwindSafe(|| drop(payload))) {
                    std::mem::forget(second);
                }
                Err(Error::new("ERR_REX_PANIC", message))
            }
        }
    }

    pub fn invoke(&self, member: &str, args: &[u8]) -> Result<Vec<u8>> {
        let entry = self
            .members
            .iter()
            .find(|m| m.name == member)
            .ok_or_else(|| {
                Error::new(
                    "ERR_REX_NO_MEMBER",
                    format!(
                        "Rust module '{}' has no web member '{member}'",
                        self.name
                    ),
                )
            })?;
        invoke_catching(entry.invoke, args)
    }
}

fn invoke_catching(invoke: BufferInvoke, args: &[u8]) -> Result<Vec<u8>> {
    match catch_unwind(AssertUnwindSafe(|| invoke(args))) {
        Ok(result) => result,
        Err(payload) => {
            let message = crate::panic_message(&*payload);
            if let Err(second) = catch_unwind(AssertUnwindSafe(|| drop(payload))) {
                std::mem::forget(second);
            }
            Err(Error::new("ERR_REX_PANIC", message))
        }
    }
}

#[cfg(feature = "js")]
use std::sync::Mutex;

#[cfg(feature = "js")]
static BUFFER_MODULES: Mutex<Vec<&'static BufferModule>> = Mutex::new(Vec::new());

/// Registers pure-Rust modules for wasm buffer dispatch (`REX_WEB`).
#[cfg(feature = "js")]
pub fn register_buffer(modules: &[&'static BufferModule]) -> Result<()> {
    let mut store = BUFFER_MODULES.lock().expect("wasm buffer module registry");
    for module in modules {
        if store.iter().any(|m| m.name == module.name) {
            return Err(Error::new(
                "ERR_REX_DUPLICATE",
                format!("duplicate Rust web module '{}'", module.name),
            ));
        }
        store.push(module);
    }
    Ok(())
}

#[cfg(feature = "js")]
pub(crate) fn find_buffer_module(name: &str) -> Option<&'static BufferModule> {
    let store = BUFFER_MODULES.lock().ok()?;
    store.iter().copied().find(|m| m.name == name)
}

#[cfg(all(feature = "js", target_arch = "wasm32"))]
pub(crate) fn invoke_buffer_module_js(
    module: &str,
    member: &str,
    args: wasm_bindgen::JsValue,
) -> Result<wasm_bindgen::JsValue> {
    let Some(descriptor) = find_buffer_module(module) else {
        return Err(Error::new(
            "ERR_REX_NO_MODULE",
            format!("no Rust web module '{module}' is registered"),
        ));
    };
    descriptor.invoke_js(member, args)
}

#[cfg(feature = "js")]
pub(crate) fn invoke_buffer_module(module: &str, member: &str, args: &[u8]) -> Result<Vec<u8>> {
    let Some(descriptor) = find_buffer_module(module) else {
        return Err(Error::new(
            "ERR_REX_NO_MODULE",
            format!("no Rust web module '{module}' is registered"),
        ));
    };
    descriptor.invoke(member, args)
}

#[cfg(not(feature = "js"))]
pub fn register_buffer(_modules: &[&'static BufferModule]) -> Result<()> {
    Ok(())
}