use crate::jni::{host, jni, new_string, show, JNIEnv, JString};
use crate::rexc::RexcSpike;
use rexc::Closure;
use std::ffi::c_void;
use std::sync::Mutex;

/// Rust closures handed to Kotlin, kept alive here.
static CLOSURES: Mutex<Vec<Closure<(i32,), i32>>> = Mutex::new(Vec::new());

// The closure-taking member, given a Rust closure.
jni!(Java_dev_rexcspike_module_RexcSpikeRust_applyClosure(env, api: i64, h: i64, value: i32) -> JString {
    let host = host(api, h);
    let times_ten = Closure::new_in(&host, |x: i32| x * 10);
    show(RexcSpike::bind(&host).and_then(|m| m.apply(value, &times_ten)))
});

// Hands Kotlin a Rust closure to call (`intHandler`), for the Kotlin-to-Rust benchmark.
jni!(Java_dev_rexcspike_module_RexcSpikeRust_installIntHandler(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    let closure = Closure::new_in(&host, |x: i32| x.wrapping_add(1));
    let result = show(RexcSpike::bind(&host).and_then(|m| m.install_int_handler(&closure)));
    CLOSURES.lock().unwrap().push(closure);
    result
});
