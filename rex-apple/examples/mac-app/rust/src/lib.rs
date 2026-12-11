//! The Rust half of the Mac example. Swift's `main` calls `mac_app_rust_run`, which binds the Rex
//! modules of the executable (`AppInfo`) and of the library target (`Counter`) through the
//! generated code and calls them: sync members, a record event and an async member. The vtables
//! are found through the static `extern "C"` references in `generated.rs`, which the linker
//! resolves; nothing is looked up by name at run time.
#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated;
pub use generated::*;

use std::future::Future;
use std::pin::pin;
use std::sync::{Arc, Condvar, Mutex};
use std::task::{Context, Poll, Wake, Waker};

#[no_mangle]
pub extern "C" fn mac_app_rust_run() -> i32 {
    match run() {
        Ok(()) => 0,
        Err(error) => {
            println!("rust: FAILED: {error}");
            1
        }
    }
}

#[no_mangle]
pub extern "C" fn mac_app_rust_multiply(a: i64, b: i64) -> i64 {
    a * b
}

fn check(condition: bool, what: &str) -> Result<(), String> {
    if condition {
        Ok(())
    } else {
        Err(what.to_string())
    }
}

fn run() -> Result<(), String> {
    let app = AppInfo::try_get().map_err(|error| error.to_string())?;
    let name = app.name().map_err(|error| error.to_string())?;
    println!("rust: AppInfo.name() = {name}");
    check(name == "rex-mac-app", "AppInfo.name")?;
    let doubled = app.double(21).map_err(|error| error.to_string())?;
    println!("rust: AppInfo.double(21) = {doubled}");
    check(doubled == 42, "AppInfo.double")?;

    let counter = Counter::try_get().map_err(|error| error.to_string())?;
    let ticks = Arc::new(Mutex::new(Vec::new()));
    let sink = ticks.clone();
    let subscription =
        counter.on_ticked(move |tick| sink.lock().unwrap().push(tick.unwrap())).map_err(|error| error.to_string())?;
    let fail = |error: rex::Error| error.to_string();
    counter.increment(2).map_err(fail)?;
    counter.increment(3).map_err(fail)?;
    drop(subscription);
    counter.increment(10).map_err(fail)?;
    let ticks = ticks.lock().unwrap().clone();
    println!("rust: Counter.ticked events = {ticks:?}");
    check(
        ticks == vec![Tick { value: 2, label: "+2".into() }, Tick { value: 5, label: "+3".into() }],
        "Counter.ticked",
    )?;
    let description = counter.describe("count=").map_err(fail)?;
    println!("rust: Counter.describe = {description}");
    check(description == "count=15", "Counter.describe")?;

    let settled = block_on(counter.settle(5)).map_err(|error| error.to_string())?;
    println!("rust: Counter.settle (async) = {settled}");
    check(settled == "settled at 15", "Counter.settle")?;
    println!("rust: generated MODULES = {MODULES:?}");
    Ok(())
}

/// Waits for a future on this thread (the example has no async runtime).
fn block_on<F: Future>(future: F) -> F::Output {
    struct Signal(Mutex<bool>, Condvar);
    impl Wake for Signal {
        fn wake(self: Arc<Self>) {
            *self.0.lock().unwrap() = true;
            self.1.notify_one();
        }
    }
    let signal = Arc::new(Signal(Mutex::new(false), Condvar::new()));
    let waker = Waker::from(signal.clone());
    let mut context = Context::from_waker(&waker);
    let mut future = pin!(future);
    loop {
        if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
            return output;
        }
        let mut woken = signal.0.lock().unwrap();
        while !*woken {
            woken = signal.1.wait(woken).unwrap();
        }
        *woken = false;
    }
}
