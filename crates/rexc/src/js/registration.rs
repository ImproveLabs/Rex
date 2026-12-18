use super::Module;
use crate::{Error, Result};

#[cfg(not(target_arch = "wasm32"))]
type Register = unsafe extern "C" fn(*const &'static Module, usize) -> usize;

#[cfg(all(not(target_arch = "wasm32"), not(target_os = "android"), not(feature = "node")))]
fn bridge() -> Result<Register> {
    extern "C" {
        fn rexc_js_register(modules: *const &'static Module, count: usize) -> usize;
    }
    Ok(rexc_js_register)
}

/// A Node add-on has no C++ host: Rust keeps the registry, and the add-on's exports read it.
#[cfg(all(not(target_arch = "wasm32"), feature = "node"))]
fn bridge() -> Result<Register> {
    Ok(super::node::register)
}

#[cfg(all(target_os = "android", not(feature = "node")))]
fn bridge() -> Result<Register> {
    use std::ffi::{c_char, c_void};
    #[link(name = "dl")]
    extern "C" {
        fn dlopen(name: *const c_char, flags: i32) -> *mut c_void;
        fn dlsym(handle: *mut c_void, name: *const c_char) -> *mut c_void;
    }
    unsafe {
        let handle = dlopen(c"libexpo-modules-v2.so".as_ptr(), 2 | 4);
        let symbol = dlsym(handle, c"rexc_js_register".as_ptr());
        if symbol.is_null() {
            return Err(Error::new("ERR_REXC_NO_HOST", "load expo-modules-v2 before registering Rust modules"));
        }
        Ok(std::mem::transmute::<*mut c_void, Register>(symbol))
    }
}

/// Register the app's modules once, before the first JavaScript lookup.
pub fn register(modules: &[&'static Module]) -> Result<()> {
    #[cfg(all(target_arch = "wasm32", feature = "js"))]
    {
        crate::web::js_bridge::wasm_register_local(modules);
        finish_register(modules, modules.len())
    }
    #[cfg(all(target_arch = "wasm32", not(feature = "js")))]
    {
        finish_register(modules, modules.len())
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let index = unsafe { bridge()?(modules.as_ptr(), modules.len()) };
        finish_register(modules, index)
    }
}

fn finish_register(modules: &[&'static Module], index: usize) -> Result<()> {
    if index == modules.len() {
        Ok(())
    } else if let Some(module) = modules.get(index) {
        Err(Error::new("ERR_REXC_DUPLICATE", format!("duplicate Rust module '{}'", module.name())))
    } else {
        Err(Error::new("ERR_REXC_ABI", "incompatible Rexc JS descriptor or registration after lookup"))
    }
}