//! Apple Group 11 (Main actor) floor benchmarks ported to Divan.
//! Runs Divan on a background thread while the process's main thread runs `CFRunLoopRun()`,
//! so `DispatchQueue.main`, `@MainActor`, and `CFRunLoopPerformBlock` have an active main run loop.
#![allow(clippy::missing_safety_doc)]

use divan::{black_box, Bencher};
use floors::*;

#[global_allocator]
static ALLOC: divan::AllocProfiler = divan::AllocProfiler::system();

fn main() {
    std::thread::spawn(|| {
        divan::main();
        std::process::exit(0);
    });
    unsafe { fl_run_main_loop() };
}

macro_rules! main_bg_benches {
    ($mod_name:ident, $mech:literal, $start:expr) => {
        mod $mod_name {
            use super::*;

            #[divan::bench(name = concat!("main-actor.bg-to-main@apple/", $mech, "-spin"))]
            fn spin(bencher: Bencher) {
                let w = Waiter::new();
                let start: Start = $start;
                bencher.bench_local(|| unsafe {
                    start(w.ctx(), done_spin);
                    black_box(w.wait_spin());
                });
            }

            #[divan::bench(name = concat!("main-actor.bg-to-main@apple/", $mech, "-ulock"))]
            fn ulock(bencher: Bencher) {
                let w = Waiter::new();
                let start: Start = $start;
                bencher.bench_local(|| unsafe {
                    start(w.ctx(), done_ulock);
                    black_box(w.wait_ulock());
                });
            }
        }
    };
}

main_bg_benches!(g11_dispatch_main_async, "dispatch-main-async", fl_main_async);
main_bg_benches!(g11_dispatch_async_f_rust, "dispatch-async-f-rust", rust_dispatch_main);
main_bg_benches!(g11_task_main_actor, "task-main-actor", fl_main_task);
main_bg_benches!(g11_task_immediate_main_actor, "task-immediate-main-actor", fl_main_task_immediate);
main_bg_benches!(g11_task_main_actor_run, "task-main-actor-run", fl_main_run_from_task);
main_bg_benches!(g11_cf_runloop_perform, "cf-runloop-perform", fl_main_cfperform);

#[divan::bench(name = "main-actor.bg-to-main@apple/dispatch-main-sync-swift")]
fn g11_dispatch_main_sync_swift(bencher: Bencher) {
    bencher.bench_local(|| unsafe { black_box(fl_main_sync()) });
}

#[divan::bench(name = "main-actor.bg-to-main@apple/dispatch-sync-f-rust")]
fn g11_dispatch_sync_f_rust(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let mut v = 0isize;
        dispatch_sync_f(main_queue(), &mut v as *mut isize as Ctx, main_sync_rust);
        black_box(v);
    });
}

// Already on the main thread: run Divan's bench_local loop synchronously on the main thread.

#[divan::bench(name = "main-actor.on-main@apple/direct-call-ref")]
fn g11_on_main_direct(bencher: Bencher) {
    let mut b = Some(bencher);
    on_main(|| {
        assert_eq!(unsafe { pthread_main_np() }, 1);
        let mut i = 0i32;
        b.take().unwrap().bench_local(|| {
            i = i.wrapping_add(1);
            unsafe { black_box(fl_add(i, 40)) };
        });
    });
}

#[divan::bench(name = "main-actor.on-main@apple/pthread-main-np")]
fn g11_on_main_pthread(bencher: Bencher) {
    let mut b = Some(bencher);
    on_main(|| {
        assert_eq!(unsafe { pthread_main_np() }, 1);
        b.take().unwrap().bench_local(|| unsafe { black_box(pthread_main_np()) });
    });
}

#[divan::bench(name = "main-actor.on-main@apple/thread-is-main-thread")]
fn g11_on_main_is_main_thread(bencher: Bencher) {
    let mut b = Some(bencher);
    on_main(|| {
        assert_eq!(unsafe { pthread_main_np() }, 1);
        let mut i = 0isize;
        b.take().unwrap().bench_local(|| {
            i = i.wrapping_add(1);
            unsafe { black_box(fl_on_main_is_main_thread(i)) };
        });
    });
}

#[divan::bench(name = "main-actor.on-main@apple/assume-isolated")]
fn g11_on_main_assume_isolated(bencher: Bencher) {
    let mut b = Some(bencher);
    on_main(|| {
        assert_eq!(unsafe { pthread_main_np() }, 1);
        let mut i = 0isize;
        b.take().unwrap().bench_local(|| {
            i = i.wrapping_add(1);
            unsafe { black_box(fl_on_main_assume(i)) };
        });
    });
}

#[divan::bench(name = "main-actor.on-main@apple/task-immediate-inline")]
fn g11_on_main_task_immediate(bencher: Bencher) {
    let mut b = Some(bencher);
    on_main(|| {
        assert_eq!(unsafe { pthread_main_np() }, 1);
        let w = Waiter::new();
        b.take().unwrap().bench_local(|| unsafe {
            fl_main_task_immediate(w.ctx(), done_spin);
            black_box(w.wait_spin());
        });
    });
}
