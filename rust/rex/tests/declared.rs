//! A module declared with `#[rex::module]`: the API it expands to, bound on the Apple backend to a vtable of ABI
//! version 2 that this test exports in place of Swift's, and to a mock with the `mock` feature. On the Android backend
//! without `mock` there is no host to bind, so the file is empty there.
#![cfg(any(feature = "mock", all(target_vendor = "apple", not(feature = "jvm"))))]

/// Where a counter starts.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Start {
    pub at: i32,
    pub label: String,
}

/// A counter on both platforms.
#[rex::module(kotlin = "dev.example.CounterModule", swift = "Counter")]
pub trait Counter {
    /// Adds two numbers.
    fn add(&self, a: i32, b: i32) -> i32;
    /// Fails, through the direct convention's error.
    fn fail(&self, code: i32) -> i64;
    fn greet(&self, name: &str) -> String;
    fn reset(&self, start: &Start) -> String;
    #[rex(get, set)]
    fn count(&self) -> i32;
}

/// A module whose Swift side was built from another declaration.
#[rex::module(swift = "Drifted")]
pub trait Drifted {
    fn add(&self, a: i32, b: i32) -> i32;
}

/// A module whose Swift side lacks a member.
#[rex::module(swift = "Missing")]
pub trait Missing {
    fn gone(&self) -> bool;
}

#[test]
fn signatures_are_the_declarations() {
    let declarations = rex_decl::read_file(include_str!("declared.rs")).unwrap();
    let module = &declarations.modules[0];
    let find = |n: &str| declarations.find(n);
    let signatures = Counter::signatures();
    for member in &module.members {
        let signature = signatures.iter().find(|s| s.name == member.js_name).unwrap();
        assert_eq!(signature.text, rex_decl::canonical::member_text(member, &find));
        assert_eq!(signature.shape.map(str::to_string), rex_decl::transport::member(member));
    }
    let setter = signatures.iter().find(|s| s.kind == rex::wire::Kind::Setter).unwrap();
    assert_eq!(setter.text, "(i32)->()");
    assert_eq!(setter.android().unwrap(), rex::wire::android_binding("(I)V", "(i32)->()"));
    assert_eq!(signatures.iter().find(|s| s.name == "reset").unwrap().text, "(Start{at:i32,label:string})->string");
}

#[cfg(feature = "mock")]
mod mocked {
    use super::*;

    struct Fake;

    impl CounterMock for Fake {
        fn add(&self, a: i32, b: i32) -> rex::Result<i32> {
            Ok(a + b)
        }
        fn greet(&self, name: &str) -> rex::Result<String> {
            Ok(format!("hello {name}"))
        }
    }

    #[test]
    fn calls_reach_the_mock() {
        let counter = Counter::get();
        assert_eq!(counter.add(1, 2).unwrap_err().code, "ERR_REX_NOT_MOCKED");
        let _mock = Counter::mock(Fake);
        assert_eq!(counter.add(1, 2).unwrap(), 3);
        assert_eq!(counter.greet("rex").unwrap(), "hello rex");
        assert_eq!(counter.count().unwrap_err().code, "ERR_REX_NOT_MOCKED");
    }
}

#[cfg(all(target_vendor = "apple", not(feature = "jvm"), not(feature = "mock")))]
mod apple {
    use super::*;
    use rex::apple::{MemberEntry, RexBuf, VTable};
    use std::ffi::{c_char, c_void};
    use std::sync::atomic::{AtomicI32, Ordering};

    extern "C" {
        fn malloc(size: usize) -> *mut c_void;
    }

    /// Bytes Rust frees with `free`, as Swift hands them over.
    fn given(bytes: &[u8], out: *mut RexBuf) {
        unsafe {
            let ptr = malloc(bytes.len().max(1)) as *mut u8;
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), ptr, bytes.len());
            *out = RexBuf { ptr, len: bytes.len(), cap: bytes.len() };
        }
    }

    static COUNT: AtomicI32 = AtomicI32::new(0);

    extern "C" fn add(_: *const c_void, a: i32, b: i32, _: *mut RexBuf) -> i32 {
        a + b
    }

    extern "C" fn fail(_: *const c_void, code: i32, error: *mut RexBuf) -> i64 {
        let mut writer = rex::Writer::new();
        rex::Encode::encode(&format!("ERR_{code}"), &mut writer);
        rex::Encode::encode("failed", &mut writer);
        given(writer.bytes(), error);
        0
    }

    extern "C" fn greet(_: *const c_void, args: *const u8, len: usize, out: *mut RexBuf) -> i32 {
        let name: String = rex::decode_all(unsafe { std::slice::from_raw_parts(args, len) }).unwrap();
        let mut writer = rex::Writer::new();
        rex::Encode::encode(&format!("hello {name}"), &mut writer);
        given(writer.bytes(), out);
        0
    }

    extern "C" fn reset(_: *const c_void, args: *const u8, len: usize, out: *mut RexBuf) -> i32 {
        let start: Start = rex::decode_all(unsafe { std::slice::from_raw_parts(args, len) }).unwrap();
        COUNT.store(start.at, Ordering::SeqCst);
        let mut writer = rex::Writer::new();
        rex::Encode::encode(&start.label, &mut writer);
        given(writer.bytes(), out);
        0
    }

    extern "C" fn count(_: *const c_void, _: *mut RexBuf) -> i32 {
        COUNT.load(Ordering::SeqCst)
    }

    extern "C" fn set_count(_: *const c_void, value: i32, _: *mut RexBuf) {
        COUNT.store(value, Ordering::SeqCst);
    }

    extern "C" fn instance() -> *const c_void {
        8 as *const c_void
    }

    const fn member(
        name: &'static std::ffi::CStr,
        text: &str,
        entry: *const c_void,
        kind: u32,
        abi: u32,
    ) -> MemberEntry {
        MemberEntry { name: name.as_ptr(), fingerprint: rex::wire::fingerprint(text), entry, kind, abi }
    }

    fn table<const N: usize>(members: [MemberEntry; N]) -> *const VTable {
        let members: &'static [MemberEntry; N] = Box::leak(Box::new(members));
        Box::leak(Box::new(VTable {
            abi_version: 2,
            count: N as u32,
            signature: c"".as_ptr() as *const c_char,
            instance,
            members: members.as_ptr(),
        }))
    }

    #[no_mangle]
    extern "C" fn rex_apple_Counter_vtable() -> *const VTable {
        static TABLE: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
        *TABLE.get_or_init(|| {
            table([
                member(c"add", "(i32,i32)->i32", add as *const c_void, 0, 0),
                member(c"fail", "(i32)->i64", fail as *const c_void, 0, 0),
                member(c"greet", "(string)->string", greet as *const c_void, 0, 1),
                member(c"reset", "(Start{at:i32,label:string})->string", reset as *const c_void, 0, 1),
                member(c"count", "()->i32", count as *const c_void, 1, 0),
                member(c"set:count", "(i32)->()", set_count as *const c_void, 2, 0),
            ]) as usize
        }) as *const VTable
    }

    #[no_mangle]
    extern "C" fn rex_apple_Drifted_vtable() -> *const VTable {
        static TABLE: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
        *TABLE.get_or_init(|| table([member(c"add", "(i64,i64)->i64", add as *const c_void, 0, 0)]) as usize)
            as *const VTable
    }

    #[no_mangle]
    extern "C" fn rex_apple_Missing_vtable() -> *const VTable {
        static TABLE: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
        *TABLE.get_or_init(|| table([member(c"add", "(i32,i32)->i32", add as *const c_void, 0, 0)]) as usize)
            as *const VTable
    }

    #[test]
    fn calls_reach_the_vtable() {
        let counter = Counter::get();
        assert_eq!(counter.add(2, 3).unwrap(), 5);
        let error = counter.fail(7).unwrap_err();
        assert_eq!((error.code.as_str(), error.message.as_str()), ("ERR_7", "failed"));
        assert_eq!(counter.greet("rex").unwrap(), "hello rex");
        assert_eq!(counter.reset(&Start { at: 4, label: "four".into() }).unwrap(), "four");
        assert_eq!(counter.count().unwrap(), 4);
        counter.set_count(9).unwrap();
        assert_eq!(counter.count().unwrap(), 9);
    }

    #[test]
    fn binding_checks_each_member() {
        let drift = Drifted::try_get().err().unwrap();
        assert_eq!(drift.code, "ERR_REX_DRIFT");
        assert!(drift.message.contains("Drifted.add"), "{}", drift.message);
        let missing = Missing::try_get().err().unwrap();
        assert_eq!(missing.code, "ERR_REX_NO_MEMBER");
        assert!(missing.message.contains("gone"), "{}", missing.message);
    }
}
