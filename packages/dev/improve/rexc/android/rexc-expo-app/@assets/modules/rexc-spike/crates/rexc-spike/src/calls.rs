use crate::jni::{get_string, host, jni, new_string, show, JNIEnv, JString};
use crate::rexc::{Ping, Point, RexcSpike};
use rexc::{Result, Subscription};
use std::ffi::c_void;
use std::sync::Mutex;

/// What Rust's `ping` subscription received, for the life of the process (it is never dropped).
static PINGS: Mutex<Vec<String>> = Mutex::new(Vec::new());
static PING_SUBSCRIPTION: Mutex<Option<Subscription>> = Mutex::new(None);

// Application.onCreate: the first calls into the module, before any React host exists.
jni!(Java_dev_rexcspike_module_RexcSpikeRust_boot(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    match RexcSpike::bind(&host) {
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

jni!(Java_dev_rexcspike_module_RexcSpikeRust_pings0(env) -> JString {
    PINGS.lock().unwrap().join(",")
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_ping(env, api: i64, h: i64, count: i32) -> JString {
    let host = host(api, h);
    show(RexcSpike::bind(&host).and_then(|m| m.send_ping(count, "rust")))
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_readNote(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    show(RexcSpike::bind(&host).and_then(|m| m.note()))
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_writeNote(env, api: i64, h: i64, note: JString) -> JString {
    let note = get_string(env, note);
    let host = host(api, h);
    show(RexcSpike::bind(&host).and_then(|m| m.set_note(&note)))
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_identity(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    show(RexcSpike::bind(&host).and_then(|m| m.identity()))
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_environment(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    RexcSpike::bind(&host).and_then(|m| m.environment()).unwrap_or_else(|e| format!("Err({})", e.code))
});
