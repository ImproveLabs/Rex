//! A member declared differently from the Swift build fails at bind time, naming it: each member is found by name
//! and compared by fingerprint (REX.md, Appendix B).
use rex::apple::{Abi, Kind, Module};
// Links the Swift library whose vtable this test reads.
use rex_apple_fixture as _;

extern "C" {
    fn rex_apple_Clipboard_vtable() -> *const rex::apple::VTable;
}

fn clipboard() -> Module {
    unsafe { Module::bind(rex_apple_Clipboard_vtable(), "Clipboard") }.unwrap()
}

#[test]
fn the_declared_member_binds() {
    clipboard().member("add", Kind::Function, "(i64,i64)->i64", Some((Abi::Direct, false))).unwrap();
}

#[test]
fn a_changed_member_fails_to_bind() {
    let error = clipboard().member("add", Kind::Function, "(i64,f64)->i64", Some((Abi::Direct, false))).err().unwrap();
    assert_eq!(error.code, "ERR_REX_DRIFT", "{error}");
    assert!(error.message.contains("'Clipboard.add' was declared differently"), "{error}");
}

#[test]
fn a_missing_member_fails_to_bind() {
    let error = clipboard().member("extra", Kind::Function, "()->()", None).err().unwrap();
    assert_eq!(error.code, "ERR_REX_NO_MEMBER", "{error}");
    assert!(error.message.contains("'extra'"), "{error}");
}

#[test]
fn a_changed_convention_fails_to_bind() {
    let error = clipboard().member("add", Kind::Function, "(i64,i64)->i64", Some((Abi::Buffer, false))).err().unwrap();
    assert_eq!(error.code, "ERR_REX_DRIFT", "{error}");
}
