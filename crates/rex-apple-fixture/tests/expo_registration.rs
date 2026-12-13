//! Expo registers every `@RexModule` of the package, from the provider its autolinking scanner generates. Runs only against the Expo build (`--cfg rex_expo`).
#![cfg(rex_expo)]
use std::ffi::{c_char, c_void, CStr};

extern "C" {
    fn rex_check_expo_start() -> *mut c_void;
    fn rex_check_expo_stop(host: *mut c_void);
    fn rex_check_expo_modules(host: *mut c_void) -> *mut c_char;
    fn rex_check_free(pointer: *mut c_char);
}

#[test]
fn expo_registers_every_rex_module_of_the_package() {
    let host = unsafe { rex_check_expo_start() };
    let pointer = unsafe { rex_check_expo_modules(host) };
    let names = unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned();
    unsafe { rex_check_free(pointer) };
    // The modules declared in `rex-apple-fixture`, `rex-counter` and `rex-apple-fixture-expo`, by name.
    let expected = "Adder,BuildInfo,Callbacks,Clipboard,Counter,Handles,Inventory,MainThread,RexBuffers,Shapes";
    assert_eq!(names, expected);
    // Expo's registry asked Rex for the instances; Rust gets the same ones.
    rex_apple_fixture::Clipboard::try_get().unwrap();
    rex_apple_fixture_expo::Counter::try_get().unwrap();
    unsafe { rex_check_expo_stop(host) };
}
