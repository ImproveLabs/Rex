use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc::Subscription;
use rexc_android_mocks as android_extra;
use std::ffi::c_void;
use std::sync::{Arc, Mutex};

// --- Activity-scoped services (Android only) --------------------------------------------------------

/// Rust's view of the activities: the lifecycle events it received, and the module it calls with ids.
pub struct ActivityWatch {
    module: android_extra::ActivityServices,
    _subscription: Subscription,
    seen: Arc<Mutex<Vec<String>>>,
    /// The same lifecycle from Rexc itself (rexc::on_activity), with no module's event in between.
    _lifecycle: Subscription,
    lifecycle: Arc<Mutex<Vec<String>>>,
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_watchActivities(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> i64 {
    let host = host(api, h);
    let module = android_extra::ActivityServices::bind(&host).expect("bind ActivityServices");
    let seen = Arc::new(Mutex::new(Vec::new()));
    let into = seen.clone();
    let subscription = module
        .on_activity_change(move |change| {
            let line = match change {
                Ok(change) => format!("{}:{}", change.activity.0, change.state),
                Err(error) => format!("error {error}"),
            };
            into.lock().unwrap().push(line);
        })
        .expect("subscribe");
    let lifecycle = Arc::new(Mutex::new(Vec::new()));
    let into = lifecycle.clone();
    let lifecycle_subscription = rexc::on_activity(move |change| {
        into.lock().unwrap().push(match change {
            rexc::android::ActivityChange::Created(id) => format!("{}:created", id.0),
            rexc::android::ActivityChange::Destroyed(id) => format!("{}:destroyed", id.0),
        });
    })
    .expect("on_activity");
    Box::into_raw(Box::new(ActivityWatch {
        module,
        _subscription: subscription,
        seen,
        _lifecycle: lifecycle_subscription,
        lifecycle,
    })) as i64
}

/// "events=[..]|ids=[..]|describe(id)=..|env=..": what Rust sees right now about [id].
#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_activityReport(
    env: JNIEnv,
    _: *mut c_void,
    watch: i64,
    id: i32,
) -> JString {
    let watch = &*(watch as *const ActivityWatch);
    let report = format!(
        "events={:?}|lifecycle={:?}|ids={}|describe={}|env={}",
        watch.seen.lock().unwrap(),
        watch.lifecycle.lock().unwrap(),
        show(watch.module.activities().map(|ids| ids.iter().map(|id| id.0).collect::<Vec<_>>())),
        match watch.module.describe(rexc::android::ActivityId(id)) {
            Ok(text) => text,
            Err(error) => format!("Err({} {:?})", error.code, error.kind()),
        },
        show(watch.module.environment()),
    );
    new_string(env, &report)
}

/// "current=..|activities=..|front=..|react=..|env=..": what a process that runs only services can and cannot do.
/// `current` is whether `rexc::android::host()` finds this process's host without the pointers Kotlin passed.
#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_serviceProcess(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let host = host(api, h);
    let code = |result: rexc::Result<String>| match result {
        Ok(text) => text,
        Err(error) => format!("Err({})", error.code),
    };
    let report = match android_extra::ActivityServices::bind(&host) {
        Ok(module) => format!(
            "current={}|activities={}|front={}|react={}|env={}",
            match rexc::android::host() {
                Ok(current) if current.id() == host.id() => "this host".to_string(),
                Ok(_) => "another host".to_string(),
                Err(error) => format!("Err({})", error.code),
            },
            show(module.activities().map(|ids| ids.len())),
            code(module.front()),
            code(module.react_package()),
            code(module.environment()),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_unwatchActivities(_: JNIEnv, _: *mut c_void, watch: i64) {
    drop(Box::from_raw(watch as *mut ActivityWatch));
}
