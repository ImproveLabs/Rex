//! Mock tests on cargo's parallel test threads: 24 tests in this file each install their own mock of the same
//! module, subscribe, send events and call members, overlapping in time. Each sees only its own mock and its own
//! events, because each test's `Mocked` guard holds the process-wide mock lock until it drops; and dropping it puts
//! the module back as it was, with no mock and no listener left behind. A thread the code under test spawns sees the
//! mock its test installed.
use rex_android_mocks::*;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Answers `add` with its own id, so a call shows whose mock answered.
struct Numbered(i32);

impl RexTestMock for Numbered {
    fn add(&self, _: i32, _: i32) -> rex::Result<i32> {
        Ok(self.0)
    }
}

fn run(id: i32) {
    let _mock = RexTest::mock(Numbered(id));
    let module = RexTest::get();
    let heard = Arc::new(Mutex::new(Vec::new()));
    let into = heard.clone();
    // Kept until the end, as code under test keeps its subscriptions: the guard removes it anyway.
    let _subscription = module.on_tick(move |tick| into.lock().unwrap().push(tick.unwrap().count)).unwrap();

    for round in 0..20 {
        module.emit_tick_event(Tick { count: id, label: format!("{id}/{round}"), at: None });
        assert_eq!(module.add(0, 0).unwrap(), id, "another test's mock answered test {id}");
        std::thread::sleep(Duration::from_micros(200));
    }
    // A thread the code under test spawns calls the module and sends an event: it sees this test's mock.
    let spawned = std::thread::spawn(move || {
        RexTest::get().emit_tick_event(Tick { count: id, label: "spawned".into(), at: None });
        RexTest::get().add(0, 0).unwrap()
    });
    assert_eq!(spawned.join().unwrap(), id);

    let heard = heard.lock().unwrap().clone();
    assert_eq!(heard.len(), 21, "test {id} heard {heard:?}");
    assert!(heard.iter().all(|&count| count == id), "test {id} heard another test's events: {heard:?}");
}

macro_rules! parallel_tests {
    ($($name:ident = $id:expr),* $(,)?) => {
        $(#[test] fn $name() { run($id); })*
    };
}

parallel_tests! {
    t01 = 1, t02 = 2, t03 = 3, t04 = 4, t05 = 5, t06 = 6, t07 = 7, t08 = 8,
    t09 = 9, t10 = 10, t11 = 11, t12 = 12, t13 = 13, t14 = 14, t15 = 15, t16 = 16,
    t17 = 17, t18 = 18, t19 = 19, t20 = 20, t21 = 21, t22 = 22, t23 = 23, t24 = 24,
}

/// Two modules mocked in one test (the lock is re-entrant on its thread), and after both guards drop, neither module
/// has a mock or a listener left.
#[test]
fn a_test_mocks_two_modules_and_leaves_nothing_behind() {
    // Held for the whole test, so no other test installs a mock between the guards dropping and the last check.
    let _exclusive = rex::mock::exclusive();
    {
        let _first = RexTest::mock(Numbered(100));
        let _second = ActivityServices::mock(NoServices);
        let _kept = RexTest::get().on_tick(|_| panic!("a listener of a finished test ran")).unwrap();
        std::mem::forget(_kept); // leaked, as a test that stores a subscription in a static would
        assert_eq!(RexTest::get().add(0, 0).unwrap(), 100);
    }
    let _mock = RexTest::mock(Numbered(200));
    // The leaked listener was removed with its test's guard: this event reaches no one.
    RexTest::get().emit_tick_event(Tick { count: 200, label: "after".into(), at: None });
    assert_eq!(RexTest::get().add(0, 0).unwrap(), 200);
    drop(_mock);
    // With every guard gone, the module has no mock again.
    assert_eq!(RexTest::get().add(0, 0).unwrap_err().code, "ERR_REX_NOT_MOCKED");
}

struct NoServices;

impl ActivityServicesMock for NoServices {}
