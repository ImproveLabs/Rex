use super::Module;
use crate::{Error, Result};

type Register = unsafe extern "C" fn(*const &'static Module, usize) -> usize;

#[cfg(not(target_os = "android"))]
fn bridge() -> Result<Register> {
    extern "C" {
        fn rex_js_register(modules: *const &'static Module, count: usize) -> usize;
    }
    Ok(rex_js_register)
}

#[cfg(target_os = "android")]
fn bridge() -> Result<Register> {
    use std::ffi::{c_char, c_void};
    #[link(name = "dl")]
    extern "C" {
        fn dlopen(name: *const c_char, flags: i32) -> *mut c_void;
        fn dlsym(handle: *mut c_void, name: *const c_char) -> *mut c_void;
    }
    // The app loads Expo separately. Standalone hosts can also export the symbol directly.
    unsafe {
        let handle = dlopen(c"libexpo-modules-v2.so".as_ptr(), 2 | 4); // NOW | NOLOAD
        let symbol = dlsym(handle, c"rex_js_register".as_ptr());
        if symbol.is_null() {
            return Err(Error::new("ERR_REX_NO_HOST", "load expo-modules-v2 before registering Rust modules"));
        }
        Ok(std::mem::transmute::<*mut c_void, Register>(symbol))
    }
}

/// Register the app's modules once, before the first JavaScript lookup.
/// The bridge retains these static descriptors for the life of the process.
pub fn register(modules: &[&'static Module]) -> Result<()> {
    let index = unsafe { bridge()?(modules.as_ptr(), modules.len()) };
    if index == modules.len() {
        Ok(())
    } else if let Some(module) = modules.get(index) {
        Err(Error::new("ERR_REX_DUPLICATE", format!("duplicate Rust module '{}'", module.name())))
    } else {
        Err(Error::new("ERR_REX_ABI", "incompatible Rex JS descriptor or registration after lookup"))
    }
}
