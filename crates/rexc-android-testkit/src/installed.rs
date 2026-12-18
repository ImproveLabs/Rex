use crate::generated::{KeyEvent, RexcTest};
use crate::jni::{host, new_string, show, JNIEnv, JString};
use rexc::android::Host;
use rexc::Closure;
use std::ffi::c_void;
use std::fmt::Write as _;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

/// Flipped to `true` when the first installed `profiles` closure is reclaimed after reinstall.
static INSTALLED_REPLACED_DROPPED: AtomicBool = AtomicBool::new(false);

struct ReplacedDropFlag;

impl Drop for ReplacedDropFlag {
    fn drop(&mut self) {
        INSTALLED_REPLACED_DROPPED.store(true, Ordering::SeqCst);
    }
}

pub fn installed_report(host: &Host) -> String {
    let mut out = String::new();
    let rexc = RexcTest::bind(host).expect("bind");

    // 1. Before install: OrNull is null, reading the property throws ERR_REXC_NOT_INSTALLED naming module & member.
    let _ = writeln!(out, "before hasProfiles: {}", show(rexc.has_profiles()));
    let _ = writeln!(out, "before hasInstalledInt: {}", show(rexc.has_installed_int()));
    let _ = writeln!(out, "before createProfile: {:?}", rexc.create_profile(1, "a").map_err(|e| e.to_string()));
    let _ = writeln!(out, "before callInstalledInt: {:?}", rexc.call_installed_int(1).map_err(|e| e.to_string()));

    // 2. Install multi-closure group by value (no `detach()` call).
    INSTALLED_REPLACED_DROPPED.store(false, Ordering::SeqCst);
    let released = Arc::new(AtomicUsize::new(0));
    {
        let flag = ReplacedDropFlag;
        let released_counter = released.clone();
        let res = rexc.install_profiles(
            Closure::new_in(host, move |event: KeyEvent| {
                let _ = &flag;
                event.code % 2 == 0
            }),
            Closure::new_in(host, move |id: i64| {
                released_counter.fetch_add(id as usize, Ordering::SeqCst);
            }),
        );
        let _ = writeln!(out, "installProfiles: {}", show(res));
    }
    let _ = writeln!(out, "after hasProfiles: {}", show(rexc.has_profiles()));
    let _ = writeln!(out, "createProfile(4): {}", show(rexc.create_profile(4, "even")));
    let _ = writeln!(out, "createProfile(3): {}", show(rexc.create_profile(3, "odd")));
    let _ = writeln!(out, "releaseProfile(7): {}", show(rexc.release_profile(7)));
    let _ = writeln!(out, "released: {}", released.load(Ordering::SeqCst));

    // 3. Reinstall replaces both closures; old closure is dropped once GC collects it.
    let released_reinstalled = released.clone();
    let res = rexc.install_profiles(
        Closure::new_in(host, |event: KeyEvent| event.code % 2 != 0),
        Closure::new_in(host, move |id: i64| {
            released_reinstalled.fetch_add((id * 10) as usize, Ordering::SeqCst);
        }),
    );
    let _ = writeln!(out, "reinstallProfiles: {}", show(res));
    let _ = writeln!(out, "after reinstall createProfile(4): {}", show(rexc.create_profile(4, "even")));
    let _ = writeln!(out, "after reinstall createProfile(3): {}", show(rexc.create_profile(3, "odd")));
    let _ = writeln!(out, "after reinstall releaseProfile(2): {}", show(rexc.release_profile(2)));
    let _ = writeln!(out, "releasedAfter: {}", released.load(Ordering::SeqCst));

    // 4. Single-closure primitive slot: install, call, reinstall.
    let res = rexc.install_installed_int(Closure::new_in(host, |x: i32| x * 2));
    let _ = writeln!(out, "installInstalledInt: {}", show(res));
    let _ = writeln!(out, "after hasInstalledInt: {}", show(rexc.has_installed_int()));
    let _ = writeln!(out, "callInstalledInt(10): {}", show(rexc.call_installed_int(10)));
    let res = rexc.install_installed_int(Closure::new_in(host, |x: i32| x + 100));
    let _ = writeln!(out, "reinstallInstalledInt: {}", show(res));
    let _ = writeln!(out, "after reinstall callInstalledInt(10): {}", show(rexc.call_installed_int(10)));

    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rexc_test_RustKit_installed(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &installed_report(&host(api, h)))
}

#[no_mangle]
pub extern "system" fn Java_rexc_test_RustKit_installedReplacedDropped(_: JNIEnv, _: *mut c_void) -> u8 {
    INSTALLED_REPLACED_DROPPED.load(Ordering::SeqCst) as u8
}
