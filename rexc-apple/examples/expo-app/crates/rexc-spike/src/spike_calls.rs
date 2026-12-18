use crate::c_strings::{give, text};
use crate::rexc::{Spike, SpikeLegacy, SpikePoint};
use std::ffi::c_char;
use std::hint::black_box;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::Instant;

static RUST_JS_REGISTERED: OnceLock<Result<(), String>> = OnceLock::new();

/// The members that every spike module has (`Spike`, and the `Module` subclass), by module name.
macro_rules! spike_modules {
    ($($name:literal => $module:ty),* $(,)?) => {
        fn early_report() -> rexc::Result<String> {
            let registration = RUST_JS_REGISTERED.get_or_init(|| {
                rexc::js::register(&[&rexc_counter::RustCounter::REXC_JS]).map_err(|error| error.to_string())
            });
            if let Err(error) = registration {
                return Err(rexc::Error::new("ERR_REXC_REGISTRATION", error.clone()));
            }
            let names = [$($name),*];
            let parts = [$({
                let module = <$module>::try_get()?;
                format!(
                    "{}{{instance={} creations={} add={} echo={}}}",
                    $name,
                    module.instance_id()?,
                    module.creations()?,
                    module.add(40, 2)?,
                    module.echo("from rust")?,
                )
            }),*];
            Ok(format!("modules={} {}", names.join(","), parts.join(" ")))
        }

        fn call(module: &str, member: &str) -> String {
            match module {
                $($name => {
                    let m = <$module>::get();
                    let result: rexc::Result<String> = match member {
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

        pub(super) fn subscribe(module: &str, event: &str, counter: Arc<AtomicI64>) -> Option<rexc::Subscription> {
            match (module, event) {
                $(($name, "pinged") => <$module>::get().on_pinged(move |_: rexc::Result<SpikePoint>| {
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
                        "echo" => for _ in 0..iterations { let _ = black_box(m.echo(black_box("hello, rexc"))); },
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

/// Calls the declared spike modules before React Native starts and reports their instances and results.
#[no_mangle]
pub extern "C" fn rexc_spike_early() -> *mut c_char {
    give(early_report().unwrap_or_else(|error| format!("early call failed: {error}")))
}

#[no_mangle]
pub unsafe extern "C" fn rexc_spike_call(module: *const c_char, member: *const c_char) -> *mut c_char {
    give(call(&text(module), &text(member)))
}

/// Nanoseconds per call of `member`, over `iterations` calls from this (the JavaScript) thread.
#[no_mangle]
pub unsafe extern "C" fn rexc_spike_bench(module: *const c_char, member: *const c_char, iterations: i64) -> f64 {
    bench(&text(module), &text(member), iterations)
}
