use crate::generated::{Point, RexcTest};
use crate::jni::{host, new_string, JNIEnv, JString};
use rexc::android::Host;
use rexc::block_on;
use std::ffi::c_void;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

// --- Several Rust threads ----------------------------------------------------------------------

pub fn threads_report(host: &Host, threads: usize, iterations: usize) -> String {
    let m = Arc::new(RexcTest::bind(host).expect("bind"));
    let names = Arc::new(Mutex::new(Vec::new()));
    let failures = Arc::new(AtomicUsize::new(0));
    let handles: Vec<_> = (0..threads)
        .map(|t| {
            let m = m.clone();
            let names = names.clone();
            let failures = failures.clone();
            std::thread::Builder::new()
                .name(format!("rust-{t}"))
                .spawn(move || {
                    for i in 0..iterations {
                        let i = i as i32;
                        let t = t as i32;
                        if m.add(t, i).ok() != Some(t + i) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        let name = format!("t{t}-{i}");
                        if m.greet(&name).ok().as_deref() != Some(&*format!("Hello, {name}")) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        let p = [Point { x: t as f64, y: i as f64 }, Point { x: t as f64, y: i as f64 }];
                        if m.centroid(&p).ok() != Some(p[0].clone()) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        if i % 50 == 0 && block_on(m.double_later(i, 0)).ok() != Some(i * 2) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                    }
                    names.lock().unwrap().push(m.thread_name().unwrap_or_default());
                })
                .unwrap()
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    let mut names = names.lock().unwrap().clone();
    names.sort();
    format!(
        "calls={} failures={} kotlinThreads={:?}",
        threads * iterations * 3,
        failures.load(Ordering::Relaxed),
        names
    )
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_threads(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    threads: i32,
    iterations: i32,
) -> JString {
    new_string(env, &threads_report(&host(api, h), threads as usize, iterations as usize))
}
