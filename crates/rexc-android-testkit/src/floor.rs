use crate::jni::{env_fn, JNIEnv};
use std::ffi::{c_char, c_void};
use std::time::Instant;

// --- The floor: a hand-written JNI static call, no Rexc ----------------------------------------

/// `iterations` calls of the static `RustKit.rawAdd(int, int)` through `CallStaticIntMethodA`, the
/// cheapest Rust-to-Kotlin call JNI offers: the floor Rexc's per-call cost is measured against.
/// Returns nanoseconds per call.
#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_rawFloor(env: JNIEnv, class: *mut c_void, iterations: i32) -> f64 {
    type GetStaticMethodId =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *const c_char, *const c_char) -> *mut c_void;
    type CallStaticIntMethodA = unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void, *const i64) -> i32;
    let get_static_method_id: GetStaticMethodId = std::mem::transmute(env_fn(env, 113));
    let call: CallStaticIntMethodA = std::mem::transmute(env_fn(env, 131));
    let method = get_static_method_id(env, class, c"rawAdd".as_ptr(), c"(II)I".as_ptr());
    let mut sink = 0i64;
    let mut run = |n: i32| {
        for i in 0..n {
            // jvalue is a 64-bit union: an int argument sits in its low 32 bits.
            let args = [i as u32 as i64, 1i64];
            sink += call(env, class, method, args.as_ptr()) as i64;
        }
    };
    run(20_000);
    let start = Instant::now();
    run(iterations);
    let ns = start.elapsed().as_nanos() as f64 / iterations as f64;
    std::hint::black_box(sink);
    ns
}

/// The floor for a call that hands back a buffer: `iterations` hand-written JNI static calls of
/// `RustKit.rawBuffer()` (a direct `ByteBuffer`), reading its address and letting go of the local reference, as
/// Rexc's `RexcBuffer` result does short of the global reference Rust keeps. Returns nanoseconds per call.
#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_rawBufferFloor(
    env: JNIEnv,
    class: *mut c_void,
    iterations: i32,
) -> f64 {
    type GetStaticMethodId =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *const c_char, *const c_char) -> *mut c_void;
    type CallStaticObjectMethodA =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void, *const i64) -> *mut c_void;
    type GetDirectBufferAddress = unsafe extern "system" fn(JNIEnv, *mut c_void) -> *mut c_void;
    type DeleteLocalRef = unsafe extern "system" fn(JNIEnv, *mut c_void);
    let get_static_method_id: GetStaticMethodId = std::mem::transmute(env_fn(env, 113));
    let call: CallStaticObjectMethodA = std::mem::transmute(env_fn(env, 116));
    let address: GetDirectBufferAddress = std::mem::transmute(env_fn(env, 230));
    let delete_local: DeleteLocalRef = std::mem::transmute(env_fn(env, 23));
    let method = get_static_method_id(env, class, c"rawBuffer".as_ptr(), c"()Ljava/nio/ByteBuffer;".as_ptr());
    let mut sink = 0usize;
    let mut run = |n: i32| {
        for _ in 0..n {
            let buffer = call(env, class, method, std::ptr::null());
            sink = sink.wrapping_add(address(env, buffer) as usize);
            delete_local(env, buffer);
        }
    };
    run(20_000);
    let start = Instant::now();
    run(iterations);
    let ns = start.elapsed().as_nanos() as f64 / iterations as f64;
    std::hint::black_box(sink);
    ns
}

/// The floor for Kotlin calling Rust: a static native method, (I)I, nothing else.
#[no_mangle]
pub extern "system" fn Java_rexc_test_RustKit_rawEcho(_: JNIEnv, _: *mut c_void, x: i32) -> i32 {
    x.wrapping_add(1)
}
