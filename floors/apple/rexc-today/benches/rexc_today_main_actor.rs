//! Rexc-today `@MainActor` benchmark on Apple, ported to Divan.
use divan::{black_box, Bencher};
use rexc_apple_fixture::MainThread;
use rexc_today::CFRunLoopRun;

#[global_allocator]
static ALLOC: divan::AllocProfiler = divan::AllocProfiler::system();

fn main() {
    std::thread::spawn(|| {
        divan::main();
        std::process::exit(0);
    });
    unsafe { CFRunLoopRun() };
}

#[divan::bench(name = "main-actor.bg-to-main@apple/rexc-today")]
fn rt_main_actor(bencher: Bencher) {
    let main = MainThread::get();
    bencher.bench_local(|| black_box(rexc::block_on(main.is_main_thread()).unwrap()));
}
