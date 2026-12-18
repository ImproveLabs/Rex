use crate::jni::{host, jni, new_string, JNIEnv, JString};
use crate::rexc::RexcSpike;
use rexc::{Result, Subscription};
use std::ffi::c_void;
use std::sync::Mutex;

static PULSES: Mutex<Vec<i32>> = Mutex::new(Vec::new());
static PULSE_SUBSCRIPTION: Mutex<Option<Subscription>> = Mutex::new(None);

jni!(Java_dev_rexcspike_module_RexcSpikeRust_pulseSubscribe(env, api: i64, h: i64) -> JString {
    let host = host(api, h);
    match RexcSpike::bind(&host).and_then(|m| m.on_pulse(|n: Result<i32>| PULSES.lock().unwrap().push(n.unwrap_or(-1)))) {
        Ok(subscription) => {
            *PULSE_SUBSCRIPTION.lock().unwrap() = Some(subscription);
            "subscribed".into()
        }
        Err(error) => format!("Err({})", error.code),
    }
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_pulseUnsubscribe0(env) -> JString {
    // Dropping the subscription unsubscribes.
    match PULSE_SUBSCRIPTION.lock().unwrap().take() {
        Some(subscription) => {
            drop(subscription);
            "unsubscribed".into()
        }
        None => "none".into(),
    }
});

jni!(Java_dev_rexcspike_module_RexcSpikeRust_pulses0(env) -> JString {
    format!("{:?}", PULSES.lock().unwrap())
});
