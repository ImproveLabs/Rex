//! The crate's code against mocks of its Kotlin modules: no JVM is loaded. Each module answers with the mock the test
//! installed, for sync, async, property, closure and event members alike; a member the mock leaves out, or a module
//! with no mock, fails with `ERR_REX_NOT_MOCKED`.
//!
//! A mock is per process, as the module it stands for is, so the cases run in order in one test.
use rex_android_mocks::*;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{Arc, Mutex};

/// A mock that answers a few members of `RexTest` and records what it was asked.
#[derive(Default)]
struct FakeRexTest {
    counter: AtomicI32,
    calls: Arc<Mutex<Vec<String>>>,
}

impl RexTestMock for FakeRexTest {
    fn centroid(&self, points: &[Point]) -> rex::Result<Point> {
        self.calls.lock().unwrap().push("centroid".into());
        if points.is_empty() {
            return Err(rex::Error::new("ERR_NO_POINTS", "no points"));
        }
        let n = points.len() as f64;
        Ok(Point { x: points.iter().map(|p| p.x).sum::<f64>() / n, y: points.iter().map(|p| p.y).sum::<f64>() / n })
    }

    fn greet(&self, name: &str) -> rex::Result<String> {
        Ok(format!("Hello, {name}"))
    }

    fn counter(&self) -> rex::Result<i32> {
        Ok(self.counter.load(Ordering::SeqCst))
    }

    fn set_counter(&self, value: i32) -> rex::Result<()> {
        self.counter.store(value, Ordering::SeqCst);
        Ok(())
    }

    fn twice(&self, f: &rex::Closure<(i32,), i32>, x: i32) -> rex::Result<i32> {
        // As Kotlin would: call the Rust closure the caller passed, twice.
        f.call((f.call((x,))?,))
    }

    fn double_later(&self, x: i32, _delay_ms: i64) -> rex::AsyncCall<i32> {
        rex::AsyncCall::from_future(async move { Ok(x * 2) })
    }

    fn emit_tick(&self, count: i32) -> rex::Result<()> {
        // The member `emitTick` beside the event `tick`: the mock's sender is `emit_tick_event`.
        RexTest::get().emit_tick_event(Tick { count, label: "mocked".into(), at: None });
        Ok(())
    }
}

struct Ticks(Arc<Mutex<Vec<i32>>>);

impl RexTestEvents for Ticks {
    fn tick(&self, tick: Tick) {
        self.0.lock().unwrap().push(tick.count);
    }
}

struct FakeServices;

impl ActivityServicesMock for FakeServices {
    fn activities(&self) -> rex::Result<Vec<rex::ActivityId>> {
        Ok(vec![rex::ActivityId(3), rex::ActivityId(7)])
    }

    fn describe(&self, activity: rex::ActivityId) -> rex::Result<String> {
        match activity.0 {
            7 => Err(rex::Error::new("ERR_ACTIVITY_GONE", "activity 7 is gone")),
            id => Ok(format!("activity {id}")),
        }
    }
}

#[test]
fn the_crate_runs_against_mocks_of_its_kotlin_modules() {
    // The lock other tests' mocks hold, so none is installed while this one checks the module with no mock.
    let _exclusive = rex::mock::exclusive();
    // No mock yet: the call fails, naming the module and member, instead of reaching for a JVM.
    let error = greet_centre(&[]).unwrap_err();
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("ERR_REX_NOT_MOCKED", "Rex module 'RexTest': 'centroid' is not mocked")
    );

    let calls = Arc::new(Mutex::new(Vec::new()));
    let _mock = RexTest::mock(FakeRexTest { calls: calls.clone(), ..Default::default() });

    // Sync members, an error the mock returns, and a member it leaves out.
    assert_eq!(greet_centre(&[Point { x: 0.0, y: 0.0 }, Point { x: 2.0, y: 4.0 }]).unwrap(), "Hello, (1, 2)");
    assert_eq!(greet_centre(&[]).unwrap_err().code, "ERR_NO_POINTS");
    assert_eq!(calls.lock().unwrap().len(), 2);
    let error = RexTest::get().add(1, 2).unwrap_err();
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("ERR_REX_NOT_MOCKED", "Rex module 'RexTest': 'add' is not mocked")
    );

    // A property with its setter.
    assert_eq!(bump().unwrap(), 1);
    assert_eq!(bump().unwrap(), 2);
    assert_eq!(RexTest::get().title().unwrap_err().code, "ERR_REX_NOT_MOCKED");

    // A closure the mock calls back, and one revoked by its owner.
    assert_eq!(twice_doubled(3).unwrap(), 12);
    let revoked = rex::Closure::new(|value: i32| value);
    revoked.revoke();
    assert_eq!(RexTest::get().twice(&revoked, 1).unwrap_err().code, "ERR_REX_CLOSURE_DROPPED");

    // An async member, and one the mock leaves out.
    assert_eq!(rex::block_on(later_plus_one(20)).unwrap(), 41);
    assert_eq!(rex::block_on(RexTest::get().hang()).unwrap_err().code, "ERR_REX_NOT_MOCKED");

    // Events: the mock sends one when asked; a test sends one directly; dropping the subscription stops delivery.
    let (subscription, count) = count_ticks().unwrap();
    RexTest::get().emit_tick(1).unwrap();
    RexTest::get().emit_tick_event(Tick { count: 2, label: "direct".into(), at: Some(Point { x: 1.0, y: 1.0 }) });
    assert_eq!(count.load(Ordering::SeqCst), 2);
    drop(subscription);
    RexTest::get().emit_tick(3).unwrap();
    assert_eq!(count.load(Ordering::SeqCst), 2);

    // Every event at once: one implementation of the events trait, one subscription. It implements only `tick`.
    let heard = Arc::new(Mutex::new(Vec::new()));
    let all = RexTest::get().subscribe_all(Ticks(heard.clone())).unwrap();
    RexTest::get().emit_tick(4).unwrap();
    RexTest::get().emit_tick_event(Tick { count: 5, label: "direct".into(), at: None });
    assert_eq!(*heard.lock().unwrap(), vec![4, 5]);
    drop(all);
    RexTest::get().emit_tick(6).unwrap();
    assert_eq!(*heard.lock().unwrap(), vec![4, 5]);

    // Activity ids, which exist on every backend, and the error a gone activity gives.
    assert_eq!(describe_activities().unwrap_err().code, "ERR_REX_NOT_MOCKED");
    let _mock = ActivityServices::mock(FakeServices);
    let error = describe_activities().unwrap_err();
    assert_eq!(error.kind(), rex::ErrorKind::ActivityGone);
    assert_eq!(ActivityServices::get().describe(rex::ActivityId(3)).unwrap(), "activity 3");

    // Two modules of the same name in two manifests are two Rust types, each with its own mock.
    assert_eq!(ExtraClipboard::get().read().unwrap_err().message, "Rex module 'Clipboard': 'read' is not mocked");

    // A second mock replaces the first.
    struct Quiet;
    impl RexTestMock for Quiet {}
    let _mock = RexTest::mock(Quiet);
    assert_eq!(RexTest::get().greet("x").unwrap_err().code, "ERR_REX_NOT_MOCKED");
}
