use crate::declared::{Counter, Tick};
use crate::executor::block_on;
use mac_app_info::AppInfo;
use std::sync::{Arc, Mutex};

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
    Ok(())
}
