//! A binding generated from another Swift signature fails at bind time, naming the member.
use rex_apple_fixture::Clipboard;

extern "C" {
    fn rex_apple_Clipboard_vtable() -> *const rex::apple::VTable;
}

#[test]
fn a_changed_member_fails_to_bind() {
    let stale = Clipboard::SIGNATURE.replace("add(a:Int,b:Int)->Int", "add(a:Int,b:Double)->Int");
    let error =
        unsafe { rex::apple::Module::bind(rex_apple_Clipboard_vtable(), Clipboard::NAME, &stale) }.err().unwrap();
    assert_eq!(
        error.to_string(),
        "ERR_REX_DRIFT: Rex module 'Clipboard': the Swift member 'add(a:Int,b:Int)->Int[direct]' differs from 'add(a:Int,b:Double)->Int[direct]', which this Rust code was generated from; regenerate the bindings"
    );
    let missing = format!("{};extra()->()[buffer]", Clipboard::SIGNATURE);
    let error =
        unsafe { rex::apple::Module::bind(rex_apple_Clipboard_vtable(), Clipboard::NAME, &missing) }.err().unwrap();
    assert!(
        error.message.starts_with("Rex module 'Clipboard': the Swift module has no member 'extra()->()[buffer]'"),
        "{error}"
    );
}
