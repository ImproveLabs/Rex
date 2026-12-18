use crate::c_strings::text;
use crate::spike_calls::subscribe;
use std::collections::HashMap;
use std::ffi::c_char;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

struct Listeners {
    subscriptions: HashMap<(String, String), rexc::Subscription>,
    counters: HashMap<(String, String), Arc<AtomicI64>>,
}

fn listeners() -> &'static Mutex<Listeners> {
    static LISTENERS: OnceLock<Mutex<Listeners>> = OnceLock::new();
    LISTENERS.get_or_init(|| Mutex::new(Listeners { subscriptions: HashMap::new(), counters: HashMap::new() }))
}

#[no_mangle]
pub unsafe extern "C" fn rexc_spike_subscribe(module: *const c_char, event: *const c_char) {
    let key = (text(module), text(event));
    let mut listeners = listeners().lock().unwrap();
    let counter = listeners.counters.entry(key.clone()).or_default().clone();
    if let Some(subscription) = subscribe(&key.0, &key.1, counter) {
        listeners.subscriptions.insert(key, subscription);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rexc_spike_unsubscribe(module: *const c_char, event: *const c_char) {
    let key = (text(module), text(event));
    let subscription = listeners().lock().unwrap().subscriptions.remove(&key);
    drop(subscription);
}

#[no_mangle]
pub unsafe extern "C" fn rexc_spike_received(module: *const c_char, event: *const c_char) -> i64 {
    let key = (text(module), text(event));
    listeners().lock().unwrap().counters.get(&key).map_or(0, |c| c.load(Ordering::SeqCst))
}
