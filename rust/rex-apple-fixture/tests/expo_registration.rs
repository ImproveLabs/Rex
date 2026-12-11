//! Expo registers every `@RexModule` of the package, from the provider generated out of the scanner's
//! manifest, with no list written by hand. Runs only against the Expo build (`--cfg rex_expo`).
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
    let mut expected: Vec<&str> =
        rex_apple_fixture::MODULES.iter().chain(rex_apple_fixture::expo::MODULES).copied().collect();
    expected.sort();
    assert_eq!(names, expected.join(","));
    // Expo's registry asked Rex for the instances; Rust gets the same ones.
    rex_apple_fixture::bind_all().unwrap();
    rex_apple_fixture::expo::bind_all().unwrap();
    unsafe { rex_check_expo_stop(host) };
}
