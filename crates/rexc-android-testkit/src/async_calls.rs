use crate::generated::RexcTest;
use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc::android::Host;
use rexc::{block_on, poll_once};
use std::ffi::c_void;
use std::fmt::Write as _;

// --- Async calls ---------------------------------------------------------------------------------

pub fn async_report(host: &Host) -> String {
    let m = RexcTest::bind(host).expect("bind");
    let mut out = String::new();
    let _ = writeln!(out, "doubleLater={}", show(block_on(m.double_later(21, 20))));
    let _ = writeln!(out, "doubleLaterNow={}", show(block_on(m.double_later(5, 0))));
    let error = block_on(m.fail("E_TEST")).unwrap_err();
    let _ = writeln!(out, "fail={}|{}", error.code, error.message);

    // Cancellation: poll the call once (it starts the coroutine), then drop the future.
    let mut hang = Box::pin(m.hang());
    let first = poll_once(&mut hang);
    let _ = writeln!(out, "hangPending={}", first.is_pending());
    drop(hang);
    let _ = writeln!(out, "hangDropped=true");

    // Many calls in flight at once, joined in any order.
    let futures: Vec<_> = (0..8).map(|i| Box::pin(m.double_later(i, 5))).collect();
    let results: Vec<i32> = futures.into_iter().map(|f| block_on(f).unwrap()).collect();
    let _ = writeln!(out, "inFlight={:?}", results);
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_asyncCalls(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &async_report(&host(api, h)))
}
