use crate::generated::{RexcTest, Tick};
use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc::android::Host;
use rexc::{Result, Subscription};
use std::ffi::c_void;
use std::sync::{Arc, Mutex};

// --- Events ------------------------------------------------------------------------------------

pub struct Sink {
    _module: RexcTest,
    subscription: Option<Subscription>,
    seen: Arc<Mutex<Vec<String>>>,
}

pub fn subscribe(host: &Host) -> Box<Sink> {
    let m = RexcTest::bind(host).expect("bind");
    let seen = Arc::new(Mutex::new(Vec::new()));
    let into = seen.clone();
    let subscription = m
        .on_tick(move |tick: Result<Tick>| {
            let line = match tick {
                Ok(tick) => format!("{}:{}:{:?}", tick.count, tick.label, tick.at.map(|p| (p.x, p.y))),
                Err(error) => format!("error {error}"),
            };
            into.lock().unwrap().push(line);
        })
        .expect("subscribe");
    Box::new(Sink { _module: m, subscription: Some(subscription), seen })
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_subscribe(_: JNIEnv, _: *mut c_void, api: i64, h: i64) -> i64 {
    Box::into_raw(subscribe(&host(api, h))) as i64
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_received(env: JNIEnv, _: *mut c_void, sink: i64) -> JString {
    let sink = &*(sink as *const Sink);
    let seen = sink.seen.lock().unwrap().join(",");
    new_string(env, &seen)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_unsubscribe(_: JNIEnv, _: *mut c_void, sink: i64) {
    let mut sink = Box::from_raw(sink as *mut Sink);
    sink.subscription.take();
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_emit(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    count: i32,
) -> JString {
    let m = RexcTest::bind(&host(api, h)).expect("bind");
    let results: Vec<String> = (1..=count).map(|i| show(m.send_tick(i))).collect();
    new_string(env, &results.join(","))
}
