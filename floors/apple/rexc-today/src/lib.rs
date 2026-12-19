//! Shared fixtures and libmalloc allocation audit helper for `rexc-today`.
use std::sync::atomic::{AtomicUsize, Ordering};

pub type MallocLogger = extern "C" fn(u32, usize, usize, usize, usize, u32);
extern "C" {
    pub static mut malloc_logger: Option<MallocLogger>;
}
#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    pub fn CFRunLoopRun();
}

static ALLOC_COUNT: AtomicUsize = AtomicUsize::new(0);
static ALLOC_BYTES: AtomicUsize = AtomicUsize::new(0);

extern "C" fn count_alloc(kind: u32, _arg1: usize, arg2: usize, arg3: usize, _result: usize, _num: u32) {
    if kind & 2 != 0 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        ALLOC_BYTES.fetch_add(if (kind & 4) != 0 { arg3 } else { arg2 }, Ordering::Relaxed);
    }
}

pub fn measure_allocs(iters: usize, mut f: impl FnMut()) -> (f64, f64) {
    f();
    ALLOC_COUNT.store(0, Ordering::SeqCst);
    ALLOC_BYTES.store(0, Ordering::SeqCst);
    unsafe { malloc_logger = Some(count_alloc) };
    for _ in 0..iters {
        f();
    }
    unsafe { malloc_logger = None };
    (
        ALLOC_COUNT.load(Ordering::SeqCst) as f64 / iters as f64,
        ALLOC_BYTES.load(Ordering::SeqCst) as f64 / iters as f64,
    )
}

pub fn strings() -> Vec<(&'static str, String)> {
    let mut ascii1k = String::new();
    while ascii1k.len() < 1024 {
        ascii1k.push_str("The quick brown fox jumps over the lazy dog. ");
    }
    ascii1k.truncate(1024);
    let mut uni1k = String::new();
    'outer: loop {
        for c in "Grüße, 世界! ünïçø ".chars() {
            if uni1k.len() + c.len_utf8() > 1024 {
                break 'outer;
            }
            uni1k.push(c);
        }
    }
    vec![
        ("ascii-16", "abcdefghijklmnop".into()),
        ("nonascii-16", "Grüße, 世界! ünïçø".into()),
        ("ascii-1k", ascii1k),
        ("nonascii-1k", uni1k),
    ]
}
