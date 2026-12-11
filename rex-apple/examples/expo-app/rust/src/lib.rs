//! The Rust side of the Expo app spike. The app links this static library; the harness module
//! (`module/ios/Harness.swift`) calls these functions for the JavaScript driver (`app/App.js`), and
//! the app delegate calls `rex_spike_early` before React Native starts. The typed API of the app's
//! Rex modules is generated from their Swift source (`build.rs`).
#![allow(clippy::missing_safety_doc)]

#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated;
pub use generated::*;

use std::collections::HashMap;
use std::ffi::{c_char, CStr, CString};
use std::hint::black_box;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Instant;

fn text(pointer: *const c_char) -> String {
    unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned()
}

fn give(string: String) -> *mut c_char {
    CString::new(string).unwrap().into_raw()
}

#[no_mangle]
pub unsafe extern "C" fn rex_spike_free(string: *mut c_char) {
    if !string.is_null() {
        drop(CString::from_raw(string));
    }
}

/// The members that every spike module has (`Spike`, and the `Module` subclass), by module name.
macro_rules! spike_modules {
    ($($name:literal => $module:ty),* $(,)?) => {
        fn call(module: &str, member: &str) -> String {
            match module {
                $($name => {
                    let m = <$module>::get();
                    let result: rex::Result<String> = match member {
                        "instanceId" => m.instance_id(),
                        "creations" => m.creations().map(|n| n.to_string()),
                        "hooks" => m.hooks().map(|hooks| hooks.join(",")),
                        "clearHooks" => m.clear_hooks().map(|()| "ok".into()),
                        "add" => m.add(40, 2).map(|n| n.to_string()),
                        "echo" => m.echo("from rust"),
                        "roundTrip" => m.round_trip(&SpikePoint { x: 1.5, y: -2.0, label: "rust".into(), tags: vec!["a".into(), "b".into()] }).map(|p| format!("{p:?}")),
                        "ping" => m.ping("from rust").map(|()| "ok".into()),
                        _ => Ok(format!("unknown member {member}")),
                    };
                    result.unwrap_or_else(|error| format!("Err({error})"))
                })*
                _ => format!("unknown module {module}"),
            }
        }

        fn subscribe(module: &str, event: &str, counter: Arc<AtomicI64>) -> Option<rex::Subscription> {
            match (module, event) {
                $(($name, "pinged") => <$module>::get().on_pinged(move |_: rex::Result<SpikePoint>| {
                    counter.fetch_add(1, Ordering::SeqCst);
                }).ok(),)*
                _ => None,
            }
        }

        fn bench(module: &str, member: &str, iterations: i64) -> f64 {
            match module {
                $($name => {
                    let m = <$module>::get();
                    let point = SpikePoint { x: 1.5, y: -2.0, label: "bench".into(), tags: vec!["a".into(), "b".into()] };
                    let start = Instant::now();
                    match member {
                        "add" => for i in 0..iterations { let _ = black_box(m.add(black_box(i), 1)); },
                        "noop" => for _ in 0..iterations { let _ = black_box(m.noop()); },
                        "echo" => for _ in 0..iterations { let _ = black_box(m.echo(black_box("hello, rex"))); },
                        "roundTrip" => for _ in 0..iterations { let _ = black_box(m.round_trip(black_box(&point))); },
                        _ => return -1.0,
                    }
                    start.elapsed().as_nanos() as f64 / iterations as f64
                })*
                _ => -1.0,
            }
        }
    };
}

spike_modules! {
    "Spike" => Spike,
    "SpikeLegacy" => SpikeLegacy,
}

/// Runs before React Native starts: binds every module of the manifest (creating each instance in
/// the Rex registry) and calls the spike module.
#[no_mangle]
pub extern "C" fn rex_spike_early() -> *mut c_char {
    let report = match bind_all() {
        Err(error) => format!("bind failed: {error}"),
        Ok(()) => {
            let parts: Vec<String> = MODULES
                .iter()
                .map(|module| {
                    format!(
                        "{module}{{instance={} creations={} add={} echo={}}}",
                        call(module, "instanceId"),
                        call(module, "creations"),
                        call(module, "add"),
                        call(module, "echo")
                    )
                })
                .collect();
            format!("modules={} {}", MODULES.join(","), parts.join(" "))
        }
    };
    give(report)
}

#[no_mangle]
pub unsafe extern "C" fn rex_spike_call(module: *const c_char, member: *const c_char) -> *mut c_char {
    give(call(&text(module), &text(member)))
}

struct Listeners {
    subscriptions: HashMap<(String, String), rex::Subscription>,
    counters: HashMap<(String, String), Arc<AtomicI64>>,
}

fn listeners() -> &'static Mutex<Listeners> {
    static LISTENERS: OnceLock<Mutex<Listeners>> = OnceLock::new();
    LISTENERS.get_or_init(|| Mutex::new(Listeners { subscriptions: HashMap::new(), counters: HashMap::new() }))
}

#[no_mangle]
pub unsafe extern "C" fn rex_spike_subscribe(module: *const c_char, event: *const c_char) {
    let key = (text(module), text(event));
    let mut listeners = listeners().lock().unwrap();
    let counter = listeners.counters.entry(key.clone()).or_default().clone();
    if let Some(subscription) = subscribe(&key.0, &key.1, counter) {
        listeners.subscriptions.insert(key, subscription);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rex_spike_unsubscribe(module: *const c_char, event: *const c_char) {
    let key = (text(module), text(event));
    let subscription = listeners().lock().unwrap().subscriptions.remove(&key);
    drop(subscription);
}

#[no_mangle]
pub unsafe extern "C" fn rex_spike_received(module: *const c_char, event: *const c_char) -> i64 {
    let key = (text(module), text(event));
    listeners().lock().unwrap().counters.get(&key).map_or(0, |c| c.load(Ordering::SeqCst))
}

/// Nanoseconds per call of `member`, over `iterations` calls from this (the JavaScript) thread.
#[no_mangle]
pub unsafe extern "C" fn rex_spike_bench(module: *const c_char, member: *const c_char, iterations: i64) -> f64 {
    bench(&text(module), &text(member), iterations)
}
