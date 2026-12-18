use crate::buffer_layouts;
use crate::generated::{Point, RexcBuffers, RexcTest};
use crate::jni::{host, new_string, JNIEnv, JString};
use rexc::android::Host;
use std::ffi::c_void;
use std::fmt::Write as _;
use std::time::Instant;

// --- Benchmark --------------------------------------------------------------------------------

pub fn bench_report(host: &Host, iterations: usize) -> String {
    let m = RexcTest::bind(host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut out = String::new();
    // Warm up: let the JIT compile the trampolines.
    for i in 0..20_000 {
        let _ = m.add(i, 1);
        let _ = m.greet("Rexc");
        let _ = m.centroid(&points);
    }
    let time = |f: &mut dyn FnMut(i32)| {
        let start = Instant::now();
        for i in 0..iterations as i32 {
            f(i);
        }
        start.elapsed().as_nanos() as f64 / iterations as f64
    };
    let mut sink = 0i64;
    let add = time(&mut |i| sink += m.add(i, 1).unwrap() as i64);
    let scale = time(&mut |i| sink += m.scale(i as f64, 2.0).unwrap() as i64);
    let greet = time(&mut |_| sink += m.greet("Rexc").unwrap().len() as i64);
    let centroid = time(&mut |_| sink += m.centroid(&points).unwrap().x as i64);
    let counter = time(&mut |_| sink += m.counter().unwrap() as i64);
    let _ = write!(
        out,
        "add(Int,Int)={add:.1}ns scale(Double,Double)={scale:.1}ns greet(String)={greet:.1}ns centroid(List<Point>)={centroid:.1}ns counter(get)={counter:.1}ns sink={sink}"
    );
    out
}

/// Calls one member `iterations` times on the calling thread, for JVM allocation counting and the ART benchmark:
/// 0 `add`, 1 `greet`, 2 `centroid`, 3 the `counter` property, 4 `add` through `RexcTest::try_get()` on every call,
/// 5 `RexcBuffers.frame()` (a `RexcBuffer` result, let go at once), 6 the same and a typed view of it.
pub fn run_loop(host: &Host, kind: i32, iterations: usize) -> i64 {
    let m = RexcTest::bind(host).expect("bind");
    let buffers = RexcBuffers::bind(host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut sink = 0i64;
    for i in 0..iterations as i32 {
        sink += match kind {
            0 => m.add(i, 1).unwrap() as i64,
            1 => m.greet("Rexc").unwrap().len() as i64,
            2 => m.centroid(&points).unwrap().x as i64,
            3 => m.counter().unwrap() as i64,
            4 => RexcTest::try_get().unwrap().add(i, 1).unwrap() as i64,
            5 => rexc::rexc_buffer::Region::len(&buffers.frame().unwrap()) as i64,
            6 => {
                use rexc::rexc_buffer::RegionExt;
                let frame = buffers.frame().unwrap();
                let view = frame.view::<buffer_layouts::Frame>().unwrap();
                std::hint::black_box(&view);
                1
            }
            _ => 0,
        };
    }
    sink
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_bench(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    iterations: i32,
) -> JString {
    new_string(env, &bench_report(&host(api, h), iterations as usize))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_loop(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    kind: i32,
    iterations: i32,
) -> i64 {
    run_loop(&host(api, h), kind, iterations as usize)
}
