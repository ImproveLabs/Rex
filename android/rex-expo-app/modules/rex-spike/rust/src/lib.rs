//! The spike module's Rust side. Everything it calls comes from `bindings`, generated at build time
//! from the module's compile-time manifest. JNI is spoken by hand (a few JNIEnv functions).

#[allow(clippy::all, dead_code, unused, non_snake_case, non_camel_case_types)]
pub mod bindings {
    include!(concat!(env!("OUT_DIR"), "/rex_bindings.rs"));
}

/// The module, declared in Rust: `generated/kotlin` holds its Kotlin Spec and records.
#[allow(dead_code)]
mod declared;

use bindings::{Ping, Point, RexSpike};
use rex::android::Host;
use rex::{Closure, Result, Subscription};
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::Mutex;

type JNIEnv = *const *const *const c_void;
type JString = *mut c_void;

unsafe fn env_fn(env: JNIEnv, index: usize) -> *const c_void {
    *(*env).add(index)
}

unsafe fn new_string(env: JNIEnv, value: &str) -> JString {
    let f: unsafe extern "system" fn(JNIEnv, *const c_char) -> JString = std::mem::transmute(env_fn(env, 167));
    let value = CString::new(value.replace('\0', "?")).unwrap();
    f(env, value.as_ptr())
}

unsafe fn get_string(env: JNIEnv, value: JString) -> String {
    let get: unsafe extern "system" fn(JNIEnv, JString, *mut u8) -> *const c_char =
        std::mem::transmute(env_fn(env, 169));
    let release: unsafe extern "system" fn(JNIEnv, JString, *const c_char) = std::mem::transmute(env_fn(env, 170));
    let chars = get(env, value, std::ptr::null_mut());
    let text = CStr::from_ptr(chars).to_string_lossy().into_owned();
    release(env, value, chars);
    text
}

fn host(api: i64, host: i64) -> Host {
    unsafe { Host::from_raw(api, host) }.expect("Rex C ABI")
}

fn show<T: std::fmt::Debug>(result: Result<T>) -> String {
    match result {
        Ok(value) => format!("{value:?}"),
        Err(error) => format!("Err({})", error.code),
    }
}

/// What Rust's `ping` subscription received, for the life of the process (it is never dropped).
static PINGS: Mutex<Vec<String>> = Mutex::new(Vec::new());
static PING_SUBSCRIPTION: Mutex<Option<Subscription>> = Mutex::new(None);
static PULSES: Mutex<Vec<i32>> = Mutex::new(Vec::new());
static PULSE_SUBSCRIPTION: Mutex<Option<Subscription>> = Mutex::new(None);
/// Rust closures handed to Kotlin, kept alive here.
static CLOSURES: Mutex<Vec<Closure<(i32,), i32>>> = Mutex::new(Vec::new());

macro_rules! jni {
    ($name:ident ($env:ident $(, $arg:ident : $ty:ty)*) -> JString $body:block) => {
        #[no_mangle]
        pub unsafe extern "system" fn $name($env: JNIEnv, _class: *mut c_void $(, $arg: $ty)*) -> JString {
            let text: String = $body;
            new_string($env, &text)
        }
    };
}

// Application.onCreate: the first calls into the module, before any React host exists.
jni!(Java_dev_rexspike_module_RexSpikeRust_boot(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    match RexSpike::bind(&host) {
        Err(error) => format!("bind failed: {error}"),
        Ok(m) => {
            let subscription = m.on_ping(|ping: Result<Ping>| {
                PINGS.lock().unwrap().push(show(ping));
            });
            let subscribed = subscription.is_ok();
            *PING_SUBSCRIPTION.lock().unwrap() = subscription.ok();
            format!(
                "bound add={} greet={} centroid={} setNote={} note={} constructions={} identity={} env=[{}] subscribed={}",
                show(m.add(2, 3)),
                show(m.greet("boot")),
                show(m.centroid(&[Point { x: 0.0, y: 0.0 }, Point { x: 2.0, y: 4.0 }])),
                show(m.set_note("from-rust")),
                show(m.note()),
                show(m.construction_count()),
                show(m.identity()),
                m.environment().unwrap_or_else(|e| format!("Err({})", e.code)),
                subscribed,
            )
        }
    }
});

jni!(Java_dev_rexspike_module_RexSpikeRust_pings0(env) -> JString {
    PINGS.lock().unwrap().join(",")
});

jni!(Java_dev_rexspike_module_RexSpikeRust_ping(env, api: i64, h: i64, count: i32) -> JString {
    let host = host(api, h);
    show(RexSpike::bind(&host).and_then(|m| m.emit_ping(count, "rust")))
});

jni!(Java_dev_rexspike_module_RexSpikeRust_readNote(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    show(RexSpike::bind(&host).and_then(|m| m.note()))
});

jni!(Java_dev_rexspike_module_RexSpikeRust_writeNote(env, api: i64, h: i64, note: JString) -> JString {
    let note = get_string(env, note);
    let host = host(api, h);
    show(RexSpike::bind(&host).and_then(|m| m.set_note(&note)))
});

jni!(Java_dev_rexspike_module_RexSpikeRust_identity(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    show(RexSpike::bind(&host).and_then(|m| m.identity()))
});

jni!(Java_dev_rexspike_module_RexSpikeRust_environment(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    RexSpike::bind(&host).and_then(|m| m.environment()).unwrap_or_else(|e| format!("Err({})", e.code))
});

// The closure-taking member, given a Rust closure.
jni!(Java_dev_rexspike_module_RexSpikeRust_applyClosure(env, api: i64, h: i64, value: i32) -> JString {
    let host = host(api, h);
    let times_ten = Closure::new_in(&host, |x: i32| x * 10);
    show(RexSpike::bind(&host).and_then(|m| m.apply(value, &times_ten)))
});

jni!(Java_dev_rexspike_module_RexSpikeRust_pulseSubscribe(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    match RexSpike::bind(&host).and_then(|m| m.on_pulse(|n: Result<i32>| PULSES.lock().unwrap().push(n.unwrap_or(-1)))) {
        Ok(subscription) => {
            *PULSE_SUBSCRIPTION.lock().unwrap() = Some(subscription);
            "subscribed".into()
        }
        Err(error) => format!("Err({})", error.code),
    }
});

jni!(Java_dev_rexspike_module_RexSpikeRust_pulseUnsubscribe0(env) -> JString {
    // Dropping the subscription unsubscribes.
    match PULSE_SUBSCRIPTION.lock().unwrap().take() {
        Some(subscription) => {
            drop(subscription);
            "unsubscribed".into()
        }
        None => "none".into(),
    }
});

jni!(Java_dev_rexspike_module_RexSpikeRust_pulses0(env) -> JString {
    format!("{:?}", PULSES.lock().unwrap())
});

// Hands Kotlin a Rust closure to call (`intHandler`), for the Kotlin-to-Rust benchmark.
jni!(Java_dev_rexspike_module_RexSpikeRust_installIntHandler(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    let closure = Closure::new_in(&host, |x: i32| x.wrapping_add(1));
    let result = show(RexSpike::bind(&host).and_then(|m| m.install_int_handler(&closure)));
    CLOSURES.lock().unwrap().push(closure);
    result
});

// Rust-to-Kotlin loops: 0 add, 1 greet, 2 centroid, 3 property get (`note`).
#[no_mangle]
pub unsafe extern "system" fn Java_dev_rexspike_module_RexSpikeRust_loop(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    kind: i32,
    iterations: i32,
) -> i64 {
    let host = host(api, h);
    let m = RexSpike::bind(&host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut sink = 0i64;
    for i in 0..iterations {
        sink += match kind {
            0 => m.add(i, 1).unwrap() as i64,
            1 => m.greet("Rex").unwrap().len() as i64,
            2 => m.centroid(&points).unwrap().x as i64,
            3 => m.construction_count().unwrap() as i64,
            _ => 0,
        };
    }
    sink
}

#[no_mangle]
pub extern "system" fn Java_dev_rexspike_module_RexSpikeRust_nativeAdd(
    _: JNIEnv,
    _: *mut c_void,
    a: i32,
    b: i32,
) -> i32 {
    a.wrapping_add(b)
}
