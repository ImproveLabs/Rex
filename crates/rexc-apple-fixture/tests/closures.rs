//! Swift asking Rust for an answer: Rust closures passed for the closure parameters of `@Rexc` members.
use rexc::{AsyncClosure, Closure, Error};
use rexc_apple_fixture::{Callbacks, ClipItem};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

#[test]
fn swift_calls_a_rust_closure_inline_with_typed_arguments_and_result() {
    let callbacks = Callbacks::get();
    let caller = std::thread::current().id();
    let threads = Arc::new(Mutex::new(Vec::new()));
    let seen = threads.clone();
    let upper = Closure::try_new(move |text: String| {
        seen.lock().unwrap().push(std::thread::current().id());
        Ok(text.to_uppercase())
    });
    let mapped = callbacks.map(&["a".into(), "bc".into()], &upper).unwrap();
    assert_eq!(mapped, ["A", "BC"]);
    assert_eq!(*threads.lock().unwrap(), [caller, caller], "inline, on the calling thread");

    // A record both ways, and two arguments.
    let pin = Closure::try_new(|mut item: ClipItem, step: i64| {
        item.pinned = true;
        item.tags.push(format!("step {step}"));
        Ok(item)
    });
    let item = callbacks.adjust(&ClipItem { text: "x".into(), ..Default::default() }, &pin).unwrap();
    assert!(item.pinned);
    assert_eq!(item.tags, ["step 1"]);

    // An error from the closure reaches the Rust caller of the member with its code.
    let failing = Closure::try_new(|text: String| Err(Error::new("ERR_NOPE", format!("no {text}"))));
    let error = callbacks.map(&["a".into()], &failing).unwrap_err();
    assert_eq!((error.code.as_str(), error.message.as_str()), ("ERR_NOPE", "no a"));

    // A closure that returns nothing.
    let total = Arc::new(AtomicUsize::new(0));
    let sum = total.clone();
    callbacks
        .count(
            4,
            &Closure::try_new(move |value: i64| {
                sum.fetch_add(value as usize, Ordering::Relaxed);
                Ok(())
            }),
        )
        .unwrap();
    assert_eq!(total.load(Ordering::Relaxed), 10);
}

#[test]
fn a_stored_closure_is_called_later_from_other_threads_and_answers_dropped_after_its_owner_drops_it() {
    let callbacks = Callbacks::get();
    let calls = Arc::new(AtomicUsize::new(0));
    let counter = calls.clone();
    let suffix = Closure::try_new(move |text: String| {
        counter.fetch_add(1, Ordering::Relaxed);
        Ok(format!("{text}-stored"))
    });
    callbacks.store(&suffix).unwrap();
    let handles: Vec<_> = (0..4)
        .map(|index| std::thread::spawn(move || Callbacks::get().call_stored(&format!("t{index}")).unwrap()))
        .collect();
    let results: Vec<String> = handles.into_iter().map(|h| h.join().unwrap()).collect();
    assert_eq!(results, ["t0-stored", "t1-stored", "t2-stored", "t3-stored"]);
    assert_eq!(calls.load(Ordering::Relaxed), 4);

    // Rust drops the closure while Swift still holds it: the next call is an error, not a crash or a hang.
    drop(suffix);
    let error = std::thread::spawn(|| Callbacks::get().call_stored("late")).join().unwrap().unwrap_err();
    assert_eq!(error.code, "ERR_REXC_CLOSURE_DROPPED", "{error}");
    assert_eq!(calls.load(Ordering::Relaxed), 4, "never called after the drop");
    callbacks.release_stored().unwrap();
}

#[test]
fn a_panic_in_the_rust_closure_is_an_error() {
    let callbacks = Callbacks::get();
    let panicking = Closure::try_new(|text: String| -> Result<String, Error> { panic!("boom on {text}") });
    let error = callbacks.map(&["x".into()], &panicking).unwrap_err();
    assert_eq!(error.code, "ERR_REXC_PANIC");
    assert!(error.message.contains("boom on x"), "{}", error.message);
    // The module still works.
    assert_eq!(callbacks.twice(21).unwrap(), 42);
}

#[test]
fn the_closure_can_call_back_into_the_module() {
    let callbacks = Callbacks::get();
    // Inside Swift's call of the closure, Rust calls the same module again (and another member that takes a closure).
    let reentrant = Closure::try_new(|value: i64| {
        let module = Callbacks::get();
        let inner = Closure::try_new(|text: String| Ok(text.repeat(2)));
        let nested = module.map(&[value.to_string()], &inner)?;
        module.twice(nested[0].parse::<i64>().unwrap() % 1000)
    });
    // 3 -> "33" -> 66 -> "6666" -> 666 * 2.
    assert_eq!(callbacks.iterate(2, 3, &reentrant).unwrap(), 1332);
}

#[test]
fn a_closure_takes_eight_arguments() {
    let join = Closure::new(|a: i32, b: i64, c: f64, d: bool, e: String, f: f32, g: Vec<i32>, h: Vec<u8>| {
        format!("{a} {b} {c} {d} {e} {f} {g:?} {h:?}")
    });
    assert_eq!(Callbacks::get().spread(&join).unwrap(), "1 2 3.5 true five 6.5 [7] [8, 9]");
}

#[test]
fn an_async_closure_is_a_rust_future() {
    let callbacks = Callbacks::get();
    let delayed = AsyncClosure::new(|text: String| async move {
        // Await something that completes on another thread.
        let (sender, receiver) = std::sync::mpsc::channel();
        let length = text.len();
        std::thread::spawn(move || sender.send(length).unwrap());
        let length = receiver.recv().unwrap();
        Ok(format!("{text}:{length}"))
    });
    assert_eq!(rexc::block_on(callbacks.map_async("abc", &delayed)).unwrap(), "abc:3!");

    let failing =
        AsyncClosure::new(|_: String| async move { Err::<String, _>(Error::new("ERR_LATER", "failed later")) });
    assert_eq!(rexc::block_on(callbacks.map_async("x", &failing)).unwrap_err().code, "ERR_LATER");

    let panicking = AsyncClosure::new(|_: String| async move {
        if true {
            panic!("async boom");
        }
        Ok(String::new())
    });
    let error = rexc::block_on(callbacks.map_async("x", &panicking)).unwrap_err();
    assert_eq!(error.code, "ERR_REXC_PANIC");

    let revoked = AsyncClosure::new(|text: String| async move { Ok(text) });
    revoked.revoke();
    assert_eq!(rexc::block_on(callbacks.map_async("x", &revoked)).unwrap_err().code, "ERR_REXC_CLOSURE_DROPPED");
}
