use crate::generated::{Point, RexcTest, Tick};
use crate::jni::{get_string, host, new_string, show, JNIEnv, JString};
use rexc::android::{Host, Kind};
use std::ffi::c_void;
use std::fmt::Write as _;

// --- Drift -------------------------------------------------------------------------------------

/// Binds every member of the generated `RexcTest` bindings against `module`, one by one, and
/// reports each outcome; then shows what an unchecked bind (shape only, or nothing) lets through.
pub fn drift_report(host: &Host, module: &str) -> String {
    let mut out = String::new();
    let _ =
        writeln!(out, "bind_as={}", RexcTest::bind_as(host, module).err().map(|e| e.to_string()).unwrap_or("ok".into()));
    let target = host.module(module).expect("module");
    for signature in RexcTest::signatures() {
        let name = signature.name;
        let kind = match signature.kind {
            rexc::wire::Kind::Event => {
                // Only `tick` carries a `Tick`: the drifted module declares no other event.
                if name != "tick" {
                    continue;
                }
                let result = target.subscribe::<Tick, _>(name, &signature.fingerprint(), |_| {});
                let _ = writeln!(out, "event {name}: {}", result.err().map(|e| e.to_string()).unwrap_or("ok".into()));
                continue;
            }
            rexc::wire::Kind::Function => Kind::Function,
            rexc::wire::Kind::Getter => Kind::Getter,
            rexc::wire::Kind::Setter => Kind::Setter,
        };
        let result = target.bind(kind, name, &signature.android().expect("a Kotlin member has a shape"));
        let _ = writeln!(out, "{kind:?} {name}: {}", result.err().map(|e| e.to_string()).unwrap_or("ok".into()));
    }

    // Without the fingerprint (the shape alone, which is all JNI itself could check), the changed
    // buffer layout goes through: Rust writes two doubles per point, Kotlin reads three.
    if let Ok(centroid) = target.function("centroid", "(b)b") {
        let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
        let result = rexc::android::Call::new(&centroid).arg(&points[..]).invoke().and_then(|o| o.decode::<Point>());
        let _ = writeln!(out, "unchecked centroid: {}", show(result));
    }
    // With no check at all, a changed slot type is not caught either: the jvalue union is passed as is.
    if let Ok(add) = target.function("add", "") {
        let result = rexc::android::Call::new(&add).int(2).int(3).invoke().map(|o| o.int());
        let _ = writeln!(out, "unchecked add: {}", show(result));
    }
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_drift(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    module: JString,
) -> JString {
    let module = get_string(env, module);
    new_string(env, &drift_report(&host(api, h), &module))
}

#[allow(dead_code)]
fn _kinds_are_used(_: Kind) {}
