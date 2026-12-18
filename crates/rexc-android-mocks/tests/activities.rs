//! The activity lifecycle under mocks: `rexc::on_activity` has one shape on every backend, and a test reports the
//! lifecycle with `rexc::mock::activity`, as Android would. A mock guard scopes what a test reports, so its tests run
//! in parallel threads without seeing each other's activities.
use rexc::{ActivityChange, ActivityId};
use std::sync::{Arc, Mutex};

fn recorder() -> (Arc<Mutex<Vec<ActivityChange>>>, impl Fn(ActivityChange) + Send + Sync + 'static) {
    let heard = Arc::new(Mutex::new(Vec::new()));
    let sink = heard.clone();
    (heard, move |change| sink.lock().unwrap().push(change))
}

fn taken(heard: &Mutex<Vec<ActivityChange>>) -> Vec<ActivityChange> {
    std::mem::take(&mut *heard.lock().unwrap())
}

#[test]
fn a_listener_hears_the_activities_alive_first_then_each_change() {
    let _guard = rexc::mock::exclusive();
    let (first, listener) = recorder();
    let first_subscription = rexc::on_activity(listener).unwrap();
    assert_eq!(taken(&first), vec![], "no activity is alive in a fresh test");

    rexc::mock::activity(ActivityChange::Created(ActivityId(1))).unwrap();
    rexc::mock::activity(ActivityChange::Created(ActivityId(2))).unwrap();
    assert_eq!(taken(&first), vec![ActivityChange::Created(ActivityId(1)), ActivityChange::Created(ActivityId(2))]);

    // A later listener hears the alive activities as created, before on_activity returns.
    let (second, listener) = recorder();
    let second_subscription = rexc::on_activity(listener).unwrap();
    assert_eq!(taken(&second), vec![ActivityChange::Created(ActivityId(1)), ActivityChange::Created(ActivityId(2))]);

    rexc::mock::activity(ActivityChange::Destroyed(ActivityId(1))).unwrap();
    assert_eq!(taken(&first), vec![ActivityChange::Destroyed(ActivityId(1))]);
    assert_eq!(taken(&second), vec![ActivityChange::Destroyed(ActivityId(1))]);

    // Dropping a subscription unsubscribes.
    drop(first_subscription);
    rexc::mock::activity(ActivityChange::Destroyed(ActivityId(2))).unwrap();
    assert_eq!(taken(&first), vec![]);
    assert_eq!(taken(&second), vec![ActivityChange::Destroyed(ActivityId(2))]);
    drop(second_subscription);
}

#[test]
fn what_android_never_sends_is_refused() {
    let _guard = rexc::mock::exclusive();
    rexc::mock::activity(ActivityChange::Created(ActivityId(5))).unwrap();
    let twice = rexc::mock::activity(ActivityChange::Created(ActivityId(5))).unwrap_err();
    assert_eq!((twice.code.as_str(), twice.message.as_str()), ("ERR_REXC_MOCK_ACTIVITY", "activity 5 is already alive"));
    let unknown = rexc::mock::activity(ActivityChange::Destroyed(ActivityId(6))).unwrap_err();
    assert_eq!(unknown.message, "activity 6 is not alive");
}

#[test]
fn a_report_needs_the_guard_on_its_thread() {
    // No guard on this thread: refused, whether or not another test's thread holds one.
    let refused = rexc::mock::activity(ActivityChange::Created(ActivityId(9))).unwrap_err();
    assert_eq!(refused.code, "ERR_REXC_MOCK_ACTIVITY");
    assert!(refused.message.contains("from the thread that holds a mock guard"), "{}", refused.message);
}

#[test]
fn a_guard_dropping_forgets_the_activities_and_listeners_of_its_test() {
    let (heard, listener) = recorder();
    {
        let _guard = rexc::mock::exclusive();
        let subscription = rexc::on_activity(listener).unwrap();
        rexc::mock::activity(ActivityChange::Created(ActivityId(3))).unwrap();
        // Kept past the guard: the guard removes the listener all the same.
        std::mem::forget(subscription);
    }
    assert_eq!(taken(&heard), vec![ActivityChange::Created(ActivityId(3))]);
    let _guard = rexc::mock::exclusive();
    let (fresh, listener) = recorder();
    let _subscription = rexc::on_activity(listener).unwrap();
    assert_eq!(taken(&fresh), vec![], "activity 3 went with the guard");
    rexc::mock::activity(ActivityChange::Created(ActivityId(3))).unwrap();
    assert_eq!(taken(&heard), vec![], "so did the listener");
}

#[test]
fn a_module_mock_scopes_activities_too() {
    // Any guard scopes them: a module's mock() as well as exclusive().
    struct Services;
    impl rexc_android_mocks::ActivityServicesMock for Services {}
    {
        let _mock = rexc_android_mocks::ActivityServices::mock(Services);
        rexc::mock::activity(ActivityChange::Created(ActivityId(4))).unwrap();
    }
    let _guard = rexc::mock::exclusive();
    let (heard, listener) = recorder();
    let _subscription = rexc::on_activity(listener).unwrap();
    assert_eq!(taken(&heard), vec![]);
}
