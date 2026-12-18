//! `@MainActor @Rexc` members, which Rust calls as async functions that hop to the main thread. A test binary of its
//! own (`harness = false`): its main thread runs a CFRunLoop, which drains the main dispatch queue as an app's main
//! thread does, while worker threads make the calls. (`dispatch_main()` would not do: it exits the main thread, and a
//! workqueue thread then drains the main queue, so `@MainActor` code runs serialized but off the main thread.)
use rexc::block_on;
use rexc_apple_fixture::MainThread;

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFRunLoopRun();
}

fn checks() {
    let module = MainThread::get();
    assert!(!is_main(), "the caller is a worker thread");
    assert!(block_on(module.is_main_thread()).unwrap(), "the member ran on the main thread");
    assert_eq!(block_on(module.set_title("first")).unwrap(), "untitled");
    assert_eq!(block_on(module.current_title()).unwrap(), "first");
    assert_eq!(block_on(module.title_length()).unwrap(), 5);
    // Many calls from many threads at once, each hopping to the main actor.
    let handles: Vec<_> = (0..8)
        .map(|index| std::thread::spawn(move || block_on(MainThread::get().set_title(&format!("t{index}"))).unwrap()))
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    assert!(block_on(module.current_title()).unwrap().starts_with('t'));

    // A sync @MainActor member: its async form runs on the main queue from any thread; in place it fails off the
    // main thread, naming the member.
    let title = block_on(module.current_title()).unwrap();
    assert_eq!(block_on(module.peek_title()).unwrap(), title);
    let error = module.peek_title_now().unwrap_err();
    assert_eq!(error.code, "ERR_REXC_NOT_MAIN_THREAD");
    assert!(error.message.contains("MainThread.peekTitle"), "{error}");

    // No hop through the global executor: with every thread of it blocked, an async @MainActor member still runs,
    // because its task starts on the main actor. (Starting it on the global executor, then hopping, would hang.)
    let blocked = module.occupy_cooperative_pool().unwrap();
    assert!(blocked > 0, "the cooperative pool was blocked");
    let call = module.is_main_thread();
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
    while !call.is_complete() && std::time::Instant::now() < deadline {
        std::thread::sleep(std::time::Duration::from_millis(1));
    }
    let finished = call.is_complete();
    module.release_cooperative_pool(blocked).unwrap();
    assert!(finished, "an async @MainActor member waited for the global executor ({blocked} threads blocked)");
    assert!(block_on(call).unwrap());
    println!("main_actor: 9 checks passed (@MainActor members on the main thread from worker threads; sync form fails off it; no global-executor hop with {blocked} pool threads blocked)");
}

fn is_main() -> bool {
    extern "C" {
        fn pthread_main_np() -> i32;
    }
    unsafe { pthread_main_np() != 0 }
}

fn main() {
    std::thread::spawn(|| {
        let result = std::panic::catch_unwind(checks);
        std::process::exit(if result.is_ok() { 0 } else { 1 });
    });
    unsafe { CFRunLoopRun() }
    unreachable!("the run loop has no sources to finish on");
}
