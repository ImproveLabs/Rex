use crate::generated::{Mode, Point, RexcTest, Target};
use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc::android::Host;
use std::ffi::c_void;
use std::fmt::Write as _;

// --- Synchronous calls -------------------------------------------------------------------------

pub fn sync_report(host: &Host) -> String {
    let m = match RexcTest::bind(host) {
        Ok(m) => m,
        Err(error) => return format!("bind failed: {error}"),
    };
    let mut out = String::new();
    let points = [Point { x: 0.0, y: 0.0 }, Point { x: 2.0, y: 4.0 }];
    let _ = writeln!(out, "add={}", show(m.add(2, 3)));
    let _ = writeln!(out, "scale={}", show(m.scale(1.5, 4.0)));
    let _ = writeln!(out, "isEven={}", show(m.is_even(1 << 40)));
    let _ = writeln!(out, "greet={}", show(m.greet("Rexc")));
    let _ = writeln!(out, "greetUnicode={}", show(m.greet("Zażółć")));
    let _ = writeln!(out, "maybeGreet={}", show(m.maybe_greet(Some("Rust"))));
    let _ = writeln!(out, "maybeGreetNone={}", show(m.maybe_greet(None)));
    let _ = writeln!(out, "centroid={}", show(m.centroid(&points)));
    let _ = writeln!(out, "describeIndex={}", show(m.describe(Mode::Fast, &Target::Index(7))));
    let _ = writeln!(out, "describeAt={}", show(m.describe(Mode::Slow, &Target::At { x: 1.0, y: 2.0 })));
    let _ = writeln!(out, "describeNone={}", show(m.describe(Mode::Fast, &Target::None)));
    let _ = writeln!(out, "pick={} {} {}", show(m.pick(4)), show(m.pick(3)), show(m.pick(-1)));
    let _ = writeln!(out, "counterBefore={}", show(m.counter()));
    let _ = writeln!(out, "setCounter={}", show(m.set_counter(41)));
    let _ = writeln!(out, "counterAfter={}", show(m.counter()));
    let _ = writeln!(out, "title={}", show(m.title()));
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_sync(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &sync_report(&host(api, h)))
}
