//! Platform objects (`SharedRef<T>`) between Kotlin and Rust, for SharedRefTest: a Kotlin object Rust holds and uses
//! through JNI, an object Rust makes and hands to Kotlin, both through members, closures, properties and events; the
//! wrong class refused; and, on ART only, a `Surface` turned into an `ANativeWindow` and back with nothing in Rexc
//! knowing either.
//!
//! The objects are used the way an app would use them: `rexc::android::env()` and `SharedRef::as_raw()` with JNI (here
//! `toString()`, by hand) or the NDK.

use std::ffi::{c_char, c_void, CStr};
use std::sync::{Arc, Mutex};

use crate::generated::RexcTest;
use crate::{get_string, new_string, JNIEnv, JString};
use rexc::android::Host;
use rexc::{Closure, SharedRef};

/// `object.toString()`, on the calling thread (attached by `rexc::android::env()` if it was not).
fn describe(object: &SharedRef) -> String {
    unsafe {
        let env = match rexc::android::env() {
            Ok(env) => env as JNIEnv,
            Err(error) => return format!("no env: {error}"),
        };
        let get_object_class: unsafe extern "system" fn(JNIEnv, *mut c_void) -> *mut c_void =
            std::mem::transmute(crate::env_fn(env, 31));
        let get_method_id: unsafe extern "system" fn(JNIEnv, *mut c_void, *const c_char, *const c_char) -> *mut c_void =
            std::mem::transmute(crate::env_fn(env, 33));
        let call_object_method_a: unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void, *const u64) -> JString =
            std::mem::transmute(crate::env_fn(env, 36));
        let delete_local_ref: unsafe extern "system" fn(JNIEnv, *mut c_void) =
            std::mem::transmute(crate::env_fn(env, 23));
        let class = get_object_class(env, object.as_raw());
        let to_string = get_method_id(env, class, c"toString".as_ptr(), c"()Ljava/lang/String;".as_ptr());
        let text = call_object_method_a(env, object.as_raw(), to_string, std::ptr::null());
        let result = get_string(env, text);
        delete_local_ref(env, text);
        delete_local_ref(env, class);
        result
    }
}

fn same_object(a: &SharedRef, b: &SharedRef) -> bool {
    unsafe {
        let env = rexc::android::env().expect("env") as JNIEnv;
        let is_same: unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void) -> u8 =
            std::mem::transmute(crate::env_fn(env, 24));
        is_same(env, a.as_raw(), b.as_raw()) != 0
    }
}

/// A `java.lang.String` Rust made: an object no Kotlin code created.
fn rust_string(text: &str) -> SharedRef {
    unsafe {
        let env = rexc::android::env().expect("env") as JNIEnv;
        SharedRef::from_local(new_string(env, text)).expect("a new string")
    }
}

fn code<T>(result: rexc::Result<T>) -> String {
    match result {
        Ok(_) => "ok".into(),
        Err(error) => format!("{}|{:?}", error.code, error.kind()),
    }
}

pub fn report(host: &Host) -> String {
    let m = match RexcTest::bind(host) {
        Ok(m) => m,
        Err(error) => return format!("bind failed: {error}"),
    };
    let mut out = String::new();
    let mut line = |key: &str, value: String| out.push_str(&format!("{key}: {value}\n"));

    // A member's result, used on another thread (a plain one the VM never saw), then passed back as an argument.
    let token = m.make_token("a").expect("makeToken");
    let moved = token.clone();
    let elsewhere = std::thread::spawn(move || describe(&moved)).join().unwrap();
    line("member", format!("{elsewhere} name={}", m.token_name(Some(&token)).expect("tokenName")));

    // A suspend member's result: decoded while Kotlin still lends the handle, then Rust's own reference.
    let later = rexc::block_on(m.token_later("f")).expect("tokenLater");
    let moved = later.clone();
    drop(later);
    line("async_result", std::thread::spawn(move || describe(&moved)).join().unwrap());

    let none = m.maybe_token(None).expect("maybeToken(null)");
    let some = m.maybe_token(Some("b")).expect("maybeToken(b)");
    line(
        "nullable",
        format!(
            "none={} some={} name_of_none={}",
            none.is_none(),
            some.as_ref().map_or("-".into(), describe),
            m.token_name(None).expect("tokenName(null)")
        ),
    );

    // A closure's argument: lent for the call; the clone Rust keeps stays valid after it returns.
    let kept: Arc<Mutex<Option<SharedRef>>> = Arc::default();
    let keep = kept.clone();
    let use_token = Closure::new_in(host, move |token: SharedRef| {
        let text = describe(&token);
        *keep.lock().unwrap() = Some(token);
        text
    });
    let used = m.with_token("c", &use_token).expect("withToken");
    let after = kept.lock().unwrap().take().map_or("-".into(), |token| describe(&token));
    line("closure_arg", format!("{used} kept={after}"));

    // A closure's result: an object Rust made, given to Kotlin; and null.
    let made = rust_string("from rust");
    let give = made.clone();
    let from_rust = Closure::new_in(host, move || Some(give.clone()));
    let nothing = Closure::new_in(host, || -> Option<SharedRef> { None });
    line(
        "closure_result",
        format!("{} | {}", m.from_closure(&from_rust).expect("fromClosure"), m.from_closure(&nothing).expect("null")),
    );

    // A member's argument made by Rust, and the same object back from a member Kotlin stored it with.
    line("rust_object_arg", m.describe_object(&made).expect("describeObject"));
    m.hold(Some(&made)).expect("hold");
    let back = m.held().expect("held");
    line("held", format!("same={}", back.as_ref().is_some_and(|back| same_object(back, &made))));
    m.hold(None).expect("hold(null)");
    line("held_none", format!("{}", m.held().expect("held").is_none()));

    // The wrong class for a SharedRef<Token>: Kotlin refuses it before the member runs.
    line("wrong_class", code(m.token_name(Some(&made))));

    // A property.
    m.set_current_token(Some(&token)).expect("set currentToken");
    let current = m.current_token().expect("currentToken").map_or("-".into(), |token| describe(&token));
    m.set_current_token(None).expect("clear currentToken");
    line("property", format!("{current} cleared={}", m.current_token().expect("currentToken").is_none()));

    // An event payload: lent for the emit; Rust's clone outlives it.
    let heard: Arc<Mutex<Vec<SharedRef>>> = Arc::default();
    let sink = heard.clone();
    let subscription = m
        .on_token(move |token| {
            if let Ok(token) = token {
                sink.lock().unwrap().push(token)
            }
        })
        .expect("onToken");
    m.send_token("e").expect("emitToken");
    drop(subscription);
    let heard = heard.lock().unwrap().iter().map(describe).collect::<Vec<_>>().join(",");
    line("event", heard);

    out
}

// --- Liveness: a reference Rust holds keeps the object alive (SharedRefTest checks with a WeakReference) ---------

static HELD: Mutex<Option<SharedRef>> = Mutex::new(None);

pub fn keep_token(host: &Host, name: &str) -> String {
    let m = RexcTest::bind(host).expect("bind");
    let token = m.make_token(name).expect("makeToken");
    let text = describe(&token);
    *HELD.lock().unwrap() = Some(token);
    text
}

pub fn drop_token() -> bool {
    HELD.lock().unwrap().take().is_some()
}

// --- On ART: a Surface Kotlin handed over, as an ANativeWindow and back --------------------------------------------

extern "C" {
    fn dlopen(path: *const c_char, flags: i32) -> *mut c_void;
    fn dlsym(handle: *mut c_void, name: *const c_char) -> *mut c_void;
}

struct NativeWindow {
    from_surface: unsafe extern "C" fn(*mut c_void, *mut c_void) -> *mut c_void,
    to_surface: unsafe extern "C" fn(*mut c_void, *mut c_void) -> *mut c_void,
    width: unsafe extern "C" fn(*mut c_void) -> i32,
    height: unsafe extern "C" fn(*mut c_void) -> i32,
    release: unsafe extern "C" fn(*mut c_void),
}

/// The NDK's ANativeWindow functions, looked up at run time: the test kit targets API 24 and `toSurface` is API 26.
fn native_window() -> Option<NativeWindow> {
    unsafe {
        let android = dlopen(c"libandroid.so".as_ptr(), 2);
        if android.is_null() {
            return None;
        }
        let symbol = |name: &CStr| {
            let found = dlsym(android, name.as_ptr());
            (!found.is_null()).then_some(found)
        };
        Some(NativeWindow {
            from_surface: std::mem::transmute(symbol(c"ANativeWindow_fromSurface")?),
            to_surface: std::mem::transmute(symbol(c"ANativeWindow_toSurface")?),
            width: std::mem::transmute(symbol(c"ANativeWindow_getWidth")?),
            height: std::mem::transmute(symbol(c"ANativeWindow_getHeight")?),
            release: std::mem::transmute(symbol(c"ANativeWindow_release")?),
        })
    }
}

/// Takes the object Kotlin [held][RexcTest::held] as a Surface: its window's size, then a new Surface for the same
/// window, handed back with `hold`. "no window" once the Surface is released.
pub fn surface_window(host: &Host) -> String {
    let Some(ndk) = native_window() else { return "no libandroid".into() };
    let m = RexcTest::bind(host).expect("bind");
    let Some(surface) = m.held().expect("held") else { return "nothing held".into() };
    // On a thread of Rust's own, as a decoder or renderer would.
    std::thread::spawn(move || unsafe {
        let env = rexc::android::env().expect("env");
        let window = (ndk.from_surface)(env, surface.as_raw());
        if window.is_null() {
            return "no window".to_string();
        }
        let size = format!("{}x{}", (ndk.width)(window), (ndk.height)(window));
        let back = SharedRef::from_local((ndk.to_surface)(env, window));
        (ndk.release)(window);
        let back = match back {
            Ok(back) => back,
            Err(error) => return format!("{size} back failed: {error}"),
        };
        let handed = m.hold(Some(&back)).map(|_| describe(&back).starts_with("Surface"));
        format!("{size} back={}", handed.unwrap_or(false))
    })
    .join()
    .unwrap()
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_sharedRefs(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &report(&crate::host(api, h)))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_keepToken(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    name: JString,
) -> JString {
    let name = get_string(env, name);
    new_string(env, &keep_token(&crate::host(api, h), &name))
}

#[no_mangle]
pub extern "system" fn Java_rexc_test_RustKit_dropToken(_: JNIEnv, _: *mut c_void) -> u8 {
    drop_token() as u8
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_surfaceWindow(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &surface_window(&crate::host(api, h)))
}
