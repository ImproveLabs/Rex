//! Mocks of Swift modules on cargo's parallel test threads, as `rexc-android-mocks/tests/parallel.rs` for Kotlin ones:
//! 16 tests each install their own mock of `Shapes`, subscribe, send events and call members, overlapping in time.
//! Each sees only its own mock and events (its `Mocked` guard holds the process-wide mock lock), and leaves nothing
//! behind when the guard drops.
use rexc_apple_mocks::*;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Answers `describe` with its own id, so a call shows whose mock answered.
struct Numbered(i32);

impl ShapesMock for Numbered {
    fn describe(&self, _: &Shape) -> rexc::Result<String> {
        Ok(self.0.to_string())
    }
}

fn run(id: i32) {
    let _mock = Shapes::mock(Numbered(id));
    let module = Shapes::get();
    let heard = Arc::new(Mutex::new(Vec::new()));
    let into = heard.clone();
    let _subscription = module
        .on_drawn(move |shape| {
            if let Ok(Shape::Circle(radius)) = shape {
                into.lock().unwrap().push(radius as i32);
            }
        })
        .unwrap();
    for _ in 0..20 {
        module.emit_drawn(Shape::Circle(id as f64));
        assert_eq!(module.describe(&Shape::Empty).unwrap(), id.to_string(), "another test's mock answered test {id}");
        std::thread::sleep(Duration::from_micros(200));
    }
    let spawned = std::thread::spawn(move || Shapes::get().describe(&Shape::Empty).unwrap());
    assert_eq!(spawned.join().unwrap(), id.to_string());
    let heard = heard.lock().unwrap().clone();
    assert_eq!(heard.len(), 20, "test {id} heard {heard:?}");
    assert!(heard.iter().all(|&radius| radius == id), "test {id} heard another test's events: {heard:?}");
}

macro_rules! parallel_tests {
    ($($name:ident = $id:expr),* $(,)?) => {
        $(#[test] fn $name() { run($id); })*
    };
}

parallel_tests! {
    t01 = 1, t02 = 2, t03 = 3, t04 = 4, t05 = 5, t06 = 6, t07 = 7, t08 = 8,
    t09 = 9, t10 = 10, t11 = 11, t12 = 12, t13 = 13, t14 = 14, t15 = 15, t16 = 16,
}
