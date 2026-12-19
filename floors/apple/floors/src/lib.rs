//! Shared FFI bindings, fixtures, synchronization primitives, and `libmalloc` allocation
//! auditing for Apple floor benchmarks (`benches/floors.rs`, `benches/main_actor.rs`, and
//! `src/bin/alloc_audit.rs`).
#![allow(clippy::missing_safety_doc)]

use std::ffi::{c_void, CString};
use std::hint::black_box;
use std::sync::atomic::{AtomicBool, AtomicIsize, AtomicPtr, AtomicU32, AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex, OnceLock};
use std::thread::Thread;

pub type Ctx = *mut c_void;
pub type Done = unsafe extern "C" fn(Ctx, isize);
pub type BytesCb = unsafe extern "C" fn(Ctx, *const u8, isize);
pub type Start = unsafe extern "C" fn(Ctx, Done);

#[repr(C)]
#[derive(Clone, Copy)]
pub struct FlStr {
    pub ptr: *const u8,
    pub len: isize,
}

#[repr(C)]
pub struct FlItem {
    pub text: FlStr,
    pub tags: *const FlStr,
    pub tags_len: isize,
    pub pinned: bool,
    pub has_score: bool,
    pub score: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct FlSample {
    pub id: i32,
    pub ok: bool,
    pub x: f64,
    pub y: f64,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct FlPoint {
    pub x: f64,
    pub y: f64,
}

#[repr(C)]
pub struct FlEvent {
    pub kind: i32,
    pub x: f64,
    pub y: f64,
}

#[repr(C)]
pub struct FlEventS {
    pub kind: i32,
    pub x: f64,
    pub y: f64,
    pub name: FlStr,
}

#[link(name = "Floors", kind = "static")]
extern "C" {
    pub fn fl_noop();
    pub fn fl_add(a: i32, b: i32) -> i32;
    pub fn fl_add_rexc_shape(instance: *const c_void, a: i32, b: i32, error: *mut FlStr) -> i32;
    pub fn fl_module() -> Ctx;
    pub fn fl_ready_var(instance: Ctx) -> bool;
    pub fn fl_ready_let(instance: Ctx) -> bool;
    pub fn fl_ready_unchecked(instance: Ctx) -> bool;
    pub fn fl_ready_retained(instance: Ctx) -> bool;
    pub fn fl_ready_static() -> bool;

    pub fn fl_s_decoding(p: *const u8, n: isize);
    pub fn fl_s_uninit(p: *const u8, n: isize);
    pub fn fl_s_validating(p: *const u8, n: isize);
    pub fn fl_s_cstring(p: *const i8);
    pub fn fl_s_unchecked(p: *const u8, n: isize);
    pub fn fl_s_unchecked_ascii(p: *const u8, n: isize, ascii: bool);
    pub fn fl_s_ns_nocopy(p: *const u8, n: isize);
    pub fn fl_s_ns_nocopy_used(p: *const u8, n: isize);
    pub fn fl_s_memcpy_ref(p: *const u8, n: isize);
    pub fn fl_s_expo(p: *const c_void, n: isize);
    pub fn fl_s_utf16_foundation(p: *const u16, n: isize);
    pub fn fl_s_make(p: *const u8, n: isize, bridged: bool) -> Ctx;
    pub fn fl_s_with_utf8(slot: Ctx, ctx: Ctx, cb: BytesCb);
    pub fn fl_s_with_utf8_copy(slot: Ctx, ctx: Ctx, cb: BytesCb);
    pub fn fl_s_utf8cstring(slot: Ctx, ctx: Ctx, cb: BytesCb);
    pub fn fl_s_malloc(slot: Ctx, len: *mut isize) -> *mut u8;
    pub fn fl_s_expo_out(slot: Ctx, out: *mut c_void, capacity: isize) -> isize;
    pub fn fl_s_echo(p: *const u8, n: isize, ctx: Ctx, cb: BytesCb);

    pub fn fl_d_copy(p: *const u8, n: isize);
    pub fn fl_d_nocopy(p: *const u8, n: isize);
    pub fn fl_d_array(p: *const u8, n: isize);
    pub fn fl_d_make(p: *const u8, n: isize) -> Ctx;
    pub fn fl_d_with(slot: Ctx, ctx: Ctx, cb: BytesCb);
    pub fn fl_d_malloc(slot: Ctx, len: *mut isize) -> *mut u8;
    pub fn fl_d_echo(p: *const u8, n: isize, ctx: Ctx, cb: BytesCb);

    pub fn fl_rec_view_rt(v: *const FlItem, ctx: Ctx, cb: unsafe extern "C" fn(Ctx, *const FlItem));
    pub fn fl_rec_view_in(v: *const FlItem);
    pub fn fl_rec_flat_rt(input: *const u8, out: *mut u8) -> isize;
    pub fn fl_sample_ptr(i: *const FlSample, o: *mut FlSample);
    pub fn fl_sample_val(s: FlSample) -> FlSample;
    pub fn fl_point_val(p: FlPoint) -> FlPoint;
    pub fn fl_sample_flat(input: *const u8, out: *mut u8);
    pub fn fl_list_array(p: *const FlSample, n: isize, ctx: Ctx, cb: unsafe extern "C" fn(Ctx, *const FlSample, isize));
    pub fn fl_list_inplace(p: *const FlSample, n: isize, out: *mut FlSample);
    pub fn fl_list_flat(input: *const u8, n: isize, out: *mut u8);

    pub fn fl_task(ctx: Ctx, cb: Done);
    pub fn fl_task_detached(ctx: Ctx, cb: Done);
    pub fn fl_task_immediate(ctx: Ctx, cb: Done);
    pub fn fl_task_immediate_yield(ctx: Ctx, cb: Done);
    pub fn fl_dispatch_global(ctx: Ctx, cb: Done);
    pub fn fl_spawn_many(n: isize, detached: bool);
    pub fn fl_immediate_many(n: isize);
    pub fn fl_immediate_many_nocapture(n: isize);
    pub fn fl_continuation_loop(n: isize, checked: bool);
    pub fn fl_await_loop(n: isize) -> isize;
    pub fn fl_resume_pingpong(n: isize);

    pub fn fl_closure_loop(n: isize, start: isize, ctx: Ctx, f: unsafe extern "C" fn(Ctx, isize) -> isize) -> isize;
    pub fn fl_closure_wrap(ctx: Ctx, f: unsafe extern "C" fn(Ctx, isize) -> isize) -> Ctx;
    pub fn fl_closure_wrapped_loop(b: Ctx, n: isize, start: isize, throwing: bool) -> isize;

    pub fn fl_hub(
        ctx: Ctx,
        f: unsafe extern "C" fn(Ctx, *const FlEvent),
        fs: unsafe extern "C" fn(Ctx, *const FlEventS),
        fb: BytesCb,
    ) -> Ctx;
    pub fn fl_emit(hub: Ctx, n: isize, mode: isize);

    pub fn fl_ref_token(instance: Ctx) -> Ctx;
    pub fn fl_ref_release(p: Ctx);
    pub fn fl_ref_retain(p: Ctx);
    pub fn fl_ref_new() -> Ctx;
    pub fn fl_ref_weakly_held() -> Ctx;
    pub fn fl_ref_use_guaranteed(p: Ctx) -> isize;
    pub fn fl_ref_use_unretained(p: Ctx) -> isize;
    pub fn fl_ref_take(p: Ctx);

    pub fn fl_buf_loop(p: *mut u8, n: isize) -> f32;
    pub fn fl_buf_alloc_swift(n: isize, touch: bool);
    pub fn fl_buf_data(n: isize);

    pub fn fl_main_async(ctx: Ctx, cb: Done);
    pub fn fl_main_sync() -> isize;
    pub fn fl_main_task(ctx: Ctx, cb: Done);
    pub fn fl_main_task_immediate(ctx: Ctx, cb: Done);
    pub fn fl_main_run_from_task(ctx: Ctx, cb: Done);
    pub fn fl_main_cfperform(ctx: Ctx, cb: Done);
    pub fn fl_run_main_loop();
    pub fn fl_on_main_assume(x: isize) -> isize;
    pub fn fl_on_main_is_main_thread(x: isize) -> isize;

    pub fn fl_err_untyped(fail: bool, v: i32, code: *mut i32) -> i32;
    pub fn fl_err_typed(fail: bool, v: i32, code: *mut i32) -> i32;
    pub fn fl_err_code(fail: bool, v: i32, code: *mut i32) -> i32;
}

pub type MallocLogger = extern "C" fn(u32, usize, usize, usize, usize, u32);
extern "C" {
    pub static mut malloc_logger: Option<MallocLogger>;
    pub fn malloc(n: usize) -> *mut c_void;
    pub fn calloc(c: usize, n: usize) -> *mut c_void;
    pub fn free(p: *mut c_void);
    pub fn posix_memalign(p: *mut *mut c_void, align: usize, n: usize) -> i32;
    pub fn mmap(addr: *mut c_void, len: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut c_void;
    pub fn munmap(addr: *mut c_void, len: usize) -> i32;
    pub static mach_task_self_: u32;
    pub fn vm_allocate(task: u32, addr: *mut usize, size: usize, flags: i32) -> i32;
    pub fn vm_deallocate(task: u32, addr: usize, size: usize) -> i32;
    pub fn pthread_main_np() -> i32;
    pub fn __ulock_wait(op: u32, addr: *mut c_void, value: u64, timeout_us: u32) -> i32;
    pub fn __ulock_wake(op: u32, addr: *mut c_void, wake_value: u64) -> i32;
    pub fn os_sync_wait_on_address(addr: *mut c_void, value: u64, size: usize, flags: u32) -> i32;
    pub fn os_sync_wake_by_address_any(addr: *mut c_void, size: usize, flags: u32) -> i32;
    pub fn dispatch_get_global_queue(identifier: isize, flags: usize) -> *mut c_void;
    pub fn dispatch_async_f(queue: *mut c_void, ctx: Ctx, work: unsafe extern "C" fn(Ctx));
    pub fn dispatch_sync_f(queue: *mut c_void, ctx: Ctx, work: unsafe extern "C" fn(Ctx));
    pub static _dispatch_main_q: u8;
    pub fn dispatch_semaphore_create(value: isize) -> *mut c_void;
    pub fn dispatch_semaphore_wait(sem: *mut c_void, timeout: u64) -> isize;
    pub fn dispatch_semaphore_signal(sem: *mut c_void) -> isize;
    pub fn swift_retain(p: Ctx) -> Ctx;
    pub fn swift_release(p: Ctx);
}

#[link(name = "objc")]
extern "C" {
    pub fn objc_retain(p: Ctx) -> Ctx;
    pub fn objc_release(p: Ctx);
}

pub const UL_COMPARE_AND_WAIT: u32 = 1;
pub const ULF_NO_ERRNO: u32 = 0x0100_0000;

pub fn main_queue() -> *mut c_void {
    unsafe { &_dispatch_main_q as *const u8 as *mut c_void }
}

// ---- libmalloc allocation counter (Rust + Swift combined) ----

static ALLOC_COUNT: AtomicUsize = AtomicUsize::new(0);
static ALLOC_BYTES: AtomicUsize = AtomicUsize::new(0);

extern "C" fn count_alloc(kind: u32, _arg1: usize, arg2: usize, arg3: usize, _result: usize, _num: u32) {
    // MALLOC_LOG_TYPE_ALLOCATE = 2; MALLOC_LOG_TYPE_HAS_ZONE = 8.
    // For malloc/calloc/realloc: arg2 is size (for calloc, arg2 * arg3 is total bytes? In libmalloc
    // malloc_logger, arg2 is size for malloc, arg2 is count and arg3 is size for calloc, arg3 is new_size for realloc).
    if kind & 2 != 0 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        let bytes = if (kind & 4) != 0 {
            // realloc (allocate | deallocate): arg3 is new size
            arg3
        } else {
            arg2
        };
        ALLOC_BYTES.fetch_add(bytes, Ordering::Relaxed);
    }
}

pub fn measure_allocs(iters: usize, ops_per_iter: usize, mut f: impl FnMut(usize)) -> (f64, f64) {
    // Warm one iteration first so lazy one-time init does not skew counts.
    f(0);
    ALLOC_COUNT.store(0, Ordering::SeqCst);
    ALLOC_BYTES.store(0, Ordering::SeqCst);
    unsafe { malloc_logger = Some(count_alloc) };
    for i in 0..iters {
        f(i);
    }
    unsafe { malloc_logger = None };
    let total_ops = (iters * ops_per_iter) as f64;
    (
        ALLOC_COUNT.load(Ordering::SeqCst) as f64 / total_ops,
        ALLOC_BYTES.load(Ordering::SeqCst) as f64 / total_ops,
    )
}

// ---- Fixtures and helpers ----

#[inline(never)]
pub fn rust_add(a: i32, b: i32) -> i32 {
    a.wrapping_add(b)
}

pub struct StringFixture {
    pub key: &'static str,
    pub text: String,
    pub cstring: CString,
    pub utf16: Vec<u16>,
    pub native_slot: usize,
    pub bridged_slot: usize,
}

pub fn make_string_fixtures() -> Vec<StringFixture> {
    let ascii16 = "abcdefghijklmnop".to_string();
    let uni16 = "Grüße, 世界! ünïçø".to_string();
    assert_eq!(uni16.chars().count(), 16);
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
    [
        ("ascii-16", ascii16),
        ("nonascii-16", uni16),
        ("ascii-1k", ascii1k),
        ("nonascii-1k", uni1k),
    ]
    .into_iter()
    .map(|(key, text)| {
        let cstring = CString::new(text.clone()).unwrap();
        let utf16: Vec<u16> = text.encode_utf16().collect();
        let native_slot = unsafe { fl_s_make(text.as_ptr(), text.len() as isize, false) } as usize;
        let bridged_slot = unsafe { fl_s_make(text.as_ptr(), text.len() as isize, true) } as usize;
        StringFixture { key, text, cstring, utf16, native_slot, bridged_slot }
    })
    .collect()
}

pub fn string_fixtures() -> &'static [StringFixture] {
    static FIXTURES: OnceLock<Vec<StringFixture>> = OnceLock::new();
    FIXTURES.get_or_init(make_string_fixtures)
}

pub fn string_fixture(idx: usize) -> &'static StringFixture {
    &string_fixtures()[idx]
}

pub unsafe extern "C" fn take_string_unchecked(ctx: Ctx, p: *const u8, n: isize) {
    let bytes = std::slice::from_raw_parts(p, n as usize);
    *(ctx as *mut Option<String>) = Some(String::from_utf8_unchecked(bytes.to_vec()));
}
pub unsafe extern "C" fn take_string_validated(ctx: Ctx, p: *const u8, n: isize) {
    let bytes = std::slice::from_raw_parts(p, n as usize);
    *(ctx as *mut Option<String>) = Some(String::from_utf8(bytes.to_vec()).unwrap());
}
pub unsafe extern "C" fn borrow_bytes(_ctx: Ctx, p: *const u8, n: isize) {
    let bytes = std::slice::from_raw_parts(p, n as usize);
    black_box(std::str::from_utf8_unchecked(bytes));
}
pub unsafe extern "C" fn take_vec(ctx: Ctx, p: *const u8, n: isize) {
    *(ctx as *mut Option<Vec<u8>>) = Some(std::slice::from_raw_parts(p, n as usize).to_vec());
}

// ---- Records ----

#[derive(Debug, Clone, PartialEq)]
pub struct ClipItem {
    pub text: String,
    pub tags: Vec<String>,
    pub pinned: bool,
    pub score: Option<f64>,
}

pub fn sample_clip_item() -> ClipItem {
    ClipItem {
        text: "hello world".into(),
        tags: vec!["a".into(), "bb".into()],
        pinned: true,
        score: Some(1.5),
    }
}

pub fn clip_view(item: &ClipItem, tags: &mut [FlStr; 8]) -> FlItem {
    for (i, t) in item.tags.iter().enumerate() {
        tags[i] = FlStr { ptr: t.as_ptr(), len: t.len() as isize };
    }
    FlItem {
        text: FlStr { ptr: item.text.as_ptr(), len: item.text.len() as isize },
        tags: tags.as_ptr(),
        tags_len: item.tags.len() as isize,
        pinned: item.pinned,
        has_score: item.score.is_some(),
        score: item.score.unwrap_or(0.0),
    }
}

unsafe fn owned(s: FlStr) -> String {
    String::from_utf8_unchecked(std::slice::from_raw_parts(s.ptr, s.len as usize).to_vec())
}

pub unsafe extern "C" fn take_item(ctx: Ctx, v: *const FlItem) {
    let v = &*v;
    let tags = std::slice::from_raw_parts(v.tags, v.tags_len as usize).iter().map(|t| owned(*t)).collect();
    *(ctx as *mut Option<ClipItem>) = Some(ClipItem {
        text: owned(v.text),
        tags,
        pinned: v.pinned,
        score: if v.has_score { Some(v.score) } else { None },
    });
}

pub fn put_str(buf: &mut Vec<u8>, s: &str) {
    buf.extend_from_slice(&(s.len() as u32).to_le_bytes());
    buf.extend_from_slice(s.as_bytes());
}

pub struct Rd<'a>(pub &'a [u8]);
impl Rd<'_> {
    pub fn u32(&mut self) -> u32 {
        let v = u32::from_le_bytes(self.0[..4].try_into().unwrap());
        self.0 = &self.0[4..];
        v
    }
    pub fn u8(&mut self) -> u8 {
        let v = self.0[0];
        self.0 = &self.0[1..];
        v
    }
    pub fn f64(&mut self) -> f64 {
        let v = f64::from_le_bytes(self.0[..8].try_into().unwrap());
        self.0 = &self.0[8..];
        v
    }
    pub fn str(&mut self) -> String {
        let n = self.u32() as usize;
        let s = unsafe { String::from_utf8_unchecked(self.0[..n].to_vec()) };
        self.0 = &self.0[n..];
        s
    }
}

pub unsafe extern "C" fn take_samples(ctx: Ctx, p: *const FlSample, n: isize) {
    *(ctx as *mut Option<Vec<FlSample>>) = Some(std::slice::from_raw_parts(p, n as usize).to_vec());
}

pub fn put_sample(buf: &mut Vec<u8>, s: &FlSample) {
    buf.extend_from_slice(&(s.id as u32).to_le_bytes());
    buf.push(s.ok as u8);
    buf.extend_from_slice(&s.x.to_le_bytes());
    buf.extend_from_slice(&s.y.to_le_bytes());
}

pub fn get_sample(r: &mut Rd) -> FlSample {
    FlSample { id: r.u32() as i32, ok: r.u8() != 0, x: r.f64(), y: r.f64() }
}

pub fn flat_clip_rt(item: &ClipItem, inbuf: &mut Vec<u8>, outbuf: &mut [u8]) -> ClipItem {
    inbuf.clear();
    put_str(inbuf, &item.text);
    inbuf.extend_from_slice(&(item.tags.len() as u32).to_le_bytes());
    for t in &item.tags {
        put_str(inbuf, t);
    }
    inbuf.push(item.pinned as u8);
    inbuf.push(item.score.is_some() as u8);
    inbuf.extend_from_slice(&item.score.unwrap_or(0.0).to_le_bytes());
    let n = unsafe { fl_rec_flat_rt(inbuf.as_ptr(), outbuf.as_mut_ptr()) } as usize;
    let mut r = Rd(&outbuf[..n]);
    let text = r.str();
    let count = r.u32() as usize;
    let tags = (0..count).map(|_| r.str()).collect();
    let pinned = r.u8() != 0;
    let has = r.u8() != 0;
    let score = r.f64();
    ClipItem { text, tags, pinned, score: if has { Some(score) } else { None } }
}

// ---- Async primitives ----

pub trait SyncEvent: Send + Sync {
    fn signal(&self);
    fn wait(&self);
    fn register(&self) {}
}

pub struct Spin(pub AtomicU32);
impl SyncEvent for Spin {
    fn signal(&self) {
        self.0.store(1, Ordering::Release);
    }
    fn wait(&self) {
        while self.0.load(Ordering::Acquire) == 0 {
            std::hint::spin_loop();
        }
        self.0.store(0, Ordering::Relaxed);
    }
}

pub struct Ulock(pub AtomicU32, pub bool);
impl SyncEvent for Ulock {
    fn signal(&self) {
        if self.0.swap(1, Ordering::Release) == 2 {
            unsafe {
                if self.1 {
                    os_sync_wake_by_address_any(self.0.as_ptr() as Ctx, 4, 0);
                } else {
                    __ulock_wake(UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, self.0.as_ptr() as Ctx, 0);
                }
            }
        }
    }
    fn wait(&self) {
        loop {
            if self.0.compare_exchange(1, 0, Ordering::Acquire, Ordering::Relaxed).is_ok() {
                return;
            }
            let _ = self.0.compare_exchange(0, 2, Ordering::Relaxed, Ordering::Relaxed);
            unsafe {
                if self.1 {
                    os_sync_wait_on_address(self.0.as_ptr() as Ctx, 2, 4, 0);
                } else {
                    __ulock_wait(UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, self.0.as_ptr() as Ctx, 2, 0);
                }
            }
        }
    }
}

pub struct Park(pub AtomicBool, pub OnceLock<Thread>);
impl SyncEvent for Park {
    fn signal(&self) {
        self.0.store(true, Ordering::Release);
        self.1.wait().unpark();
    }
    fn wait(&self) {
        while !self.0.swap(false, Ordering::Acquire) {
            std::thread::park();
        }
    }
    fn register(&self) {
        let _ = self.1.set(std::thread::current());
    }
}

pub struct Cv(pub Mutex<bool>, pub Condvar);
impl SyncEvent for Cv {
    fn signal(&self) {
        *self.0.lock().unwrap() = true;
        self.1.notify_one();
    }
    fn wait(&self) {
        let mut g = self.0.lock().unwrap();
        while !*g {
            g = self.1.wait(g).unwrap();
        }
        *g = false;
    }
}

pub struct Sem(pub usize);
unsafe impl Send for Sem {}
unsafe impl Sync for Sem {}
impl SyncEvent for Sem {
    fn signal(&self) {
        unsafe { dispatch_semaphore_signal(self.0 as *mut c_void) };
    }
    fn wait(&self) {
        unsafe { dispatch_semaphore_wait(self.0 as *mut c_void, u64::MAX) };
    }
}

pub struct Waiter {
    pub state: AtomicU32,
    pub value: AtomicIsize,
    pub thread: Thread,
}

impl Waiter {
    pub fn new() -> Self {
        Waiter { state: AtomicU32::new(0), value: AtomicIsize::new(0), thread: std::thread::current() }
    }
    pub fn ctx(&self) -> Ctx {
        self as *const Waiter as Ctx
    }
    pub fn wait_spin(&self) -> isize {
        while self.state.load(Ordering::Acquire) == 0 {
            std::hint::spin_loop();
        }
        self.state.store(0, Ordering::Relaxed);
        self.value.load(Ordering::Relaxed)
    }
    pub fn wait_park(&self) -> isize {
        while self.state.load(Ordering::Acquire) == 0 {
            std::thread::park();
        }
        self.state.store(0, Ordering::Relaxed);
        self.value.load(Ordering::Relaxed)
    }
    pub fn wait_ulock(&self) -> isize {
        loop {
            if self.state.compare_exchange(1, 0, Ordering::Acquire, Ordering::Relaxed).is_ok() {
                return self.value.load(Ordering::Relaxed);
            }
            if self.state.compare_exchange(0, 2, Ordering::Relaxed, Ordering::Relaxed).is_ok()
                || self.state.load(Ordering::Relaxed) == 2
            {
                unsafe { __ulock_wait(UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, self.state.as_ptr() as Ctx, 2, 0) };
            }
        }
    }
}

pub unsafe extern "C" fn done_spin(ctx: Ctx, v: isize) {
    let w = &*(ctx as *const Waiter);
    w.value.store(v, Ordering::Relaxed);
    w.state.store(1, Ordering::Release);
}
pub unsafe extern "C" fn done_park(ctx: Ctx, v: isize) {
    let w = &*(ctx as *const Waiter);
    w.value.store(v, Ordering::Relaxed);
    let t = w.thread.clone();
    w.state.store(1, Ordering::Release);
    t.unpark();
}
pub unsafe extern "C" fn done_ulock(ctx: Ctx, v: isize) {
    let w = &*(ctx as *const Waiter);
    w.value.store(v, Ordering::Relaxed);
    let addr = w.state.as_ptr() as Ctx;
    if w.state.swap(1, Ordering::Release) == 2 {
        __ulock_wake(UL_COMPARE_AND_WAIT | ULF_NO_ERRNO, addr, 0);
    }
}

unsafe extern "C" fn work_spin(ctx: Ctx) {
    done_spin(ctx, black_box(42))
}
unsafe extern "C" fn work_park(ctx: Ctx) {
    done_park(ctx, black_box(42))
}
unsafe extern "C" fn work_ulock(ctx: Ctx) {
    done_ulock(ctx, black_box(42))
}

pub unsafe extern "C" fn rust_dispatch_global(ctx: Ctx, cb: Done) {
    let work: unsafe extern "C" fn(Ctx) = if cb as *const () as usize == done_spin as *const () as usize {
        work_spin
    } else if cb as *const () as usize == done_park as *const () as usize {
        work_park
    } else {
        work_ulock
    };
    dispatch_async_f(dispatch_get_global_queue(0, 0), ctx, work);
}

pub unsafe extern "C" fn rust_dispatch_main(ctx: Ctx, cb: Done) {
    let work: unsafe extern "C" fn(Ctx) = if cb as *const () as usize == done_spin as *const () as usize {
        work_spin
    } else if cb as *const () as usize == done_park as *const () as usize {
        work_park
    } else {
        work_ulock
    };
    dispatch_async_f(main_queue(), ctx, work);
}

// ---- Closures & Events ----

pub unsafe extern "C" fn step(_ctx: Ctx, v: isize) -> isize {
    v.wrapping_add(1)
}

#[derive(Debug)]
#[allow(dead_code)]
pub struct RustTap {
    pub kind: i32,
    pub x: f64,
    pub y: f64,
}
#[derive(Debug)]
#[allow(dead_code)]
pub struct RustTapS {
    pub kind: i32,
    pub x: f64,
    pub y: f64,
    pub name: String,
}

pub static EVENT_OWNED: AtomicBool = AtomicBool::new(false);

pub unsafe extern "C" fn on_tap(_ctx: Ctx, e: *const FlEvent) {
    let e = &*e;
    black_box(RustTap { kind: e.kind, x: e.x, y: e.y });
}
pub unsafe extern "C" fn on_tap_s(_ctx: Ctx, e: *const FlEventS) {
    let e = &*e;
    let name = std::str::from_utf8_unchecked(std::slice::from_raw_parts(e.name.ptr, e.name.len as usize));
    if EVENT_OWNED.load(Ordering::Relaxed) {
        black_box(RustTapS { kind: e.kind, x: e.x, y: e.y, name: name.to_owned() });
    } else {
        black_box((e.kind, e.x, e.y, name));
    }
}
pub unsafe extern "C" fn on_tap_bytes(_ctx: Ctx, p: *const u8, n: isize) {
    let mut r = Rd(std::slice::from_raw_parts(p, n as usize));
    black_box(RustTapS { kind: r.u32() as i32, x: r.f64(), y: r.f64(), name: r.str() });
}

// ---- Main actor helper ----

pub unsafe extern "C" fn main_sync_rust(ctx: Ctx) {
    *(ctx as *mut isize) = black_box(42);
}

unsafe extern "C" fn run_closure(ctx: Ctx) {
    let f = &mut *(ctx as *mut &mut dyn FnMut());
    f();
}

pub fn on_main(mut f: impl FnMut()) {
    let mut r: &mut dyn FnMut() = &mut f;
    unsafe { dispatch_sync_f(main_queue(), &mut r as *mut _ as Ctx, run_closure) };
}

// ---- Group 12: Rust-only services and errors ----

pub trait Service: Sync {
    fn call(&self, x: i32) -> i32;
}
pub struct ServiceImpl;
impl Service for ServiceImpl {
    #[inline(never)]
    fn call(&self, x: i32) -> i32 {
        x.wrapping_add(1)
    }
}
pub static SERVICE: OnceLock<&'static dyn Service> = OnceLock::new();

#[repr(C)]
pub struct Table {
    pub add: unsafe extern "C" fn(i32, i32) -> i32,
}
pub static TABLE: Table = Table { add: fl_add };
pub static CACHED_TABLE: AtomicPtr<Table> = AtomicPtr::new(std::ptr::null_mut());

#[inline(never)]
pub fn result_code(fail: bool, x: i32) -> Result<i32, u32> {
    if fail { Err(7) } else { Ok(x.wrapping_add(1)) }
}

#[inline(never)]
pub fn result_string(fail: bool, x: i32) -> Result<i32, String> {
    if fail { Err("ERR_REXC_SOMETHING".to_string()) } else { Ok(x.wrapping_add(1)) }
}
