use crate::jni::{host, JNIEnv};
use crate::rexc::{Point, RexcSpike};
use std::ffi::c_void;

// Rust-to-Kotlin loops: 0 add, 1 greet, 2 centroid, 3 property get (`note`).
#[no_mangle]
pub unsafe extern "system" fn Java_dev_rexcspike_module_RexcSpikeRust_loop(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    kind: i32,
    iterations: i32,
) -> i64 {
    let host = host(api, h);
    let m = RexcSpike::bind(&host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut sink = 0i64;
    for i in 0..iterations {
        sink += match kind {
            0 => m.add(i, 1).unwrap() as i64,
            1 => m.greet("Rexc").unwrap().len() as i64,
            2 => m.centroid(&points).unwrap().x as i64,
            3 => m.construction_count().unwrap() as i64,
            _ => 0,
        };
    }
    sink
}

#[no_mangle]
pub extern "system" fn Java_dev_rexcspike_module_RexcSpikeRust_nativeAdd(
    _: JNIEnv,
    _: *mut c_void,
    a: i32,
    b: i32,
) -> i32 {
    a.wrapping_add(b)
}
