//! End-to-end tests for `#[rexc(installed)]` closures on Apple: read before install (`ERR_REXC_NOT_INSTALLED` and
//! `...OrNull`), install then call (without `detach()`), cross-thread calls, reinstall dropping the previous closures,
//! and async installed closures.
use rexc::{AsyncClosure, Closure, Error};
use rexc_apple_fixture::{Callbacks, ClipItem};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

struct DropFlag(Arc<AtomicBool>);

impl Drop for DropFlag {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

#[test]
fn installed_closures_lifecycle_before_install_call_and_reinstall() {
    let callbacks = Callbacks::get();

    // 1. Before install: `...OrNull` returns nil, reading the property throws `ERR_REXC_NOT_INSTALLED` naming module & member.
    assert!(!callbacks.has_profiles().unwrap());
    assert!(!callbacks.has_stepper().unwrap());

    let missing_group = callbacks
        .create_profile(&ClipItem { text: "alpha".into(), ..Default::default() })
        .unwrap_err();
    assert_eq!(missing_group.code, "ERR_REXC_NOT_INSTALLED", "{missing_group}");
    assert!(missing_group.message.contains("Callbacks"), "{missing_group}");
    assert!(missing_group.message.contains("profiles"), "{missing_group}");

    let missing_single = callbacks.step_installed(1).unwrap_err();
    assert_eq!(missing_single.code, "ERR_REXC_NOT_INSTALLED", "{missing_single}");
    assert!(missing_single.message.contains("Callbacks"), "{missing_single}");
    assert!(missing_single.message.contains("stepper"), "{missing_single}");

    let missing_async = rexc::block_on(callbacks.run_async_hook("hi")).unwrap_err();
    assert_eq!(missing_async.code, "ERR_REXC_NOT_INSTALLED", "{missing_async}");
    assert!(missing_async.message.contains("Callbacks"), "{missing_async}");
    assert!(missing_async.message.contains("asyncHook"), "{missing_async}");

    // 2. Install a multi-closure group by value (no manual `detach()`); closures live until replaced.
    let first_create_dropped = Arc::new(AtomicBool::new(false));
    let first_release_dropped = Arc::new(AtomicBool::new(false));
    let released = Arc::new(AtomicUsize::new(0));
    {
        let create_flag = DropFlag(first_create_dropped.clone());
        let release_flag = DropFlag(first_release_dropped.clone());
        let released_counter = released.clone();
        callbacks
            .install_profiles(
                Closure::new(move |item: ClipItem| {
                    let _ = &create_flag;
                    item.pinned
                }),
                Closure::new(move |id: i64| {
                    let _ = &release_flag;
                    released_counter.fetch_add(id as usize, Ordering::SeqCst);
                }),
            )
            .unwrap();
    }
    assert!(callbacks.has_profiles().unwrap());
    assert!(!first_create_dropped.load(Ordering::SeqCst));
    assert!(!first_release_dropped.load(Ordering::SeqCst));

    assert!(callbacks.create_profile(&ClipItem { text: "a".into(), pinned: true, ..Default::default() }).unwrap());
    assert!(!callbacks.create_profile(&ClipItem { text: "b".into(), pinned: false, ..Default::default() }).unwrap());
    // Call from another thread to confirm Sendable + alive after the installing scope returned.
    std::thread::spawn(|| Callbacks::get().release_profile(7).unwrap()).join().unwrap();
    assert_eq!(released.load(Ordering::SeqCst), 7);

    // 3. Reinstall replaces both closures; the previous closures are dropped on Apple immediately.
    callbacks
        .install_profiles(
            Closure::try_new(|item: ClipItem| {
                if item.text == "bad" {
                    Err(Error::new("ERR_BAD_PROFILE", "bad profile"))
                } else {
                    Ok(!item.pinned)
                }
            }),
            Closure::new(|_: i64| {}),
        )
        .unwrap();
    assert!(first_create_dropped.load(Ordering::SeqCst), "old create closure dropped on reinstall");
    assert!(first_release_dropped.load(Ordering::SeqCst), "old release closure dropped on reinstall");
    assert!(!callbacks.create_profile(&ClipItem { text: "a".into(), pinned: true, ..Default::default() }).unwrap());
    let err = callbacks.create_profile(&ClipItem { text: "bad".into(), ..Default::default() }).unwrap_err();
    assert_eq!(err.code, "ERR_BAD_PROFILE");

    // 4. Single-closure primitive slot: install, call, reinstall.
    let first_stepper_dropped = Arc::new(AtomicBool::new(false));
    {
        let flag = DropFlag(first_stepper_dropped.clone());
        callbacks
            .install_stepper(Closure::new(move |v: i64| {
                let _ = &flag;
                v + 10
            }))
            .unwrap();
    }
    assert!(callbacks.has_stepper().unwrap());
    assert_eq!(callbacks.step_installed(5).unwrap(), 15);
    assert_eq!(callbacks.iterate_installed(4, 0).unwrap(), 40);
    assert_eq!(callbacks.iterate_installed_lookup(4, 0).unwrap(), 40);

    callbacks.install_stepper(Closure::new(|v: i64| v * 3)).unwrap();
    assert!(first_stepper_dropped.load(Ordering::SeqCst), "old stepper dropped on reinstall");
    assert_eq!(callbacks.step_installed(5).unwrap(), 15);
    assert_eq!(callbacks.iterate_installed(3, 1).unwrap(), 27);

    // 5. Async installed closure: install, await, reinstall.
    callbacks
        .install_async_hook(AsyncClosure::new(|text: String| async move { Ok(text.to_uppercase()) }))
        .unwrap();
    assert_eq!(rexc::block_on(callbacks.run_async_hook("ok")).unwrap(), "OK!");
    callbacks
        .install_async_hook(AsyncClosure::new(|text: String| async move { Ok(format!("{text}{text}")) }))
        .unwrap();
    assert_eq!(rexc::block_on(callbacks.run_async_hook("ok")).unwrap(), "okok!");
}
