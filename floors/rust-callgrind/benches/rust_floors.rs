//! Deterministic Rust-side floor benchmarks measured with Valgrind Callgrind via `iai-callgrind`.
//! Measures exact CPU instruction counts (`Ir`) on Linux x86_64 with zero VM-jitter sensitivity.
use iai_callgrind::{library_benchmark, library_benchmark_group, main};
use std::hint::black_box;
use std::sync::atomic::{AtomicPtr, Ordering};
use std::sync::OnceLock;

#[inline(never)]
fn rust_add(a: i32, b: i32) -> i32 {
    a.wrapping_add(b)
}

extern "C" fn c_add(a: i32, b: i32) -> i32 {
    a.wrapping_add(b)
}

trait Service: Sync {
    fn call(&self, x: i32) -> i32;
}
struct ServiceImpl;
impl Service for ServiceImpl {
    #[inline(never)]
    fn call(&self, x: i32) -> i32 {
        x.wrapping_add(1)
    }
}

static SERVICE: OnceLock<&'static dyn Service> = OnceLock::new();

#[repr(C)]
struct Table {
    add: extern "C" fn(i32, i32) -> i32,
}
static TABLE: Table = Table { add: c_add };
static CACHED: AtomicPtr<Table> = AtomicPtr::new(&TABLE as *const Table as *mut Table);

#[inline(never)]
fn result_code(fail: bool, x: i32) -> Result<i32, u32> {
    if fail { Err(7) } else { Ok(x.wrapping_add(1)) }
}

#[inline(never)]
fn result_string(fail: bool, x: i32) -> Result<i32, String> {
    if fail { Err("ERR_REXC_SOMETHING".to_string()) } else { Ok(x.wrapping_add(1)) }
}

#[derive(Clone, Copy, Default)]
struct Sample {
    id: i32,
    ok: bool,
    x: f64,
    y: f64,
}

fn put_str(buf: &mut Vec<u8>, s: &str) {
    buf.extend_from_slice(&(s.len() as u32).to_le_bytes());
    buf.extend_from_slice(s.as_bytes());
}

fn put_sample(buf: &mut Vec<u8>, s: &Sample) {
    buf.extend_from_slice(&(s.id as u32).to_le_bytes());
    buf.push(s.ok as u8);
    buf.extend_from_slice(&s.x.to_le_bytes());
    buf.extend_from_slice(&s.y.to_le_bytes());
}

struct Rd<'a>(&'a [u8]);
impl Rd<'_> {
    fn u32(&mut self) -> u32 {
        let v = u32::from_le_bytes(self.0[..4].try_into().unwrap());
        self.0 = &self.0[4..];
        v
    }
    fn u8(&mut self) -> u8 {
        let v = self.0[0];
        self.0 = &self.0[1..];
        v
    }
    fn f64(&mut self) -> f64 {
        let v = f64::from_le_bytes(self.0[..8].try_into().unwrap());
        self.0 = &self.0[8..];
        v
    }
    fn str(&mut self) -> String {
        let n = self.u32() as usize;
        let s = unsafe { String::from_utf8_unchecked(self.0[..n].to_vec()) };
        self.0 = &self.0[n..];
        s
    }
}

fn get_sample(r: &mut Rd) -> Sample {
    Sample { id: r.u32() as i32, ok: r.u8() != 0, x: r.f64(), y: r.f64() }
}

fn setup_service() -> i32 {
    let _ = SERVICE.set(&ServiceImpl);
    41
}

fn setup_block() -> Box<[u8; 4096]> {
    Box::new([0u8; 4096])
}

fn setup_samples_100() -> Vec<Sample> {
    (0..100).map(|i| Sample { id: i, ok: i % 2 == 0, x: i as f64, y: 1.0 }).collect()
}

fn setup_ascii_1k() -> String {
    let mut s = String::new();
    while s.len() < 1024 {
        s.push_str("The quick brown fox jumps over the lazy dog. ");
    }
    s.truncate(1024);
    s
}

fn setup_nonascii_1k() -> String {
    let mut s = String::new();
    'outer: loop {
        for c in "Grüße, 世界! ünïçø ".chars() {
            if s.len() + c.len_utf8() > 1024 {
                break 'outer;
            }
            s.push(c);
        }
    }
    s
}

#[library_benchmark]
fn call_rust_noinline() -> i32 {
    black_box(rust_add(black_box(2), black_box(40)))
}

#[library_benchmark]
fn call_fn_ptr_indirect() -> i32 {
    let f: extern "C" fn(i32, i32) -> i32 = black_box(c_add);
    black_box(f(black_box(2), black_box(40)))
}

#[library_benchmark]
#[bench::run(setup_service())]
fn service_direct_noinline(x: i32) -> i32 {
    black_box(ServiceImpl.call(black_box(x)))
}

#[library_benchmark]
#[bench::run(setup_service())]
fn service_oncelock_dyn(x: i32) -> i32 {
    black_box(black_box(&SERVICE).get().unwrap().call(black_box(x)))
}

#[library_benchmark]
fn service_atomic_ptr_acquire() -> i32 {
    let t = black_box(&CACHED).load(Ordering::Acquire);
    assert!(!t.is_null());
    black_box((unsafe { (*t).add })(black_box(2), black_box(40)))
}

#[library_benchmark]
fn service_atomic_ptr_relaxed() -> i32 {
    let t = black_box(&CACHED).load(Ordering::Relaxed);
    assert!(!t.is_null());
    black_box((unsafe { (*t).add })(black_box(2), black_box(40)))
}

#[library_benchmark]
fn error_result_ok_code() -> Option<i32> {
    black_box(result_code(black_box(false), black_box(41))).ok()
}

#[library_benchmark]
fn error_result_err_code() -> Option<i32> {
    black_box(result_code(black_box(true), black_box(41))).ok()
}

#[library_benchmark]
fn error_result_err_string() -> Result<i32, String> {
    black_box(result_string(black_box(true), black_box(41)))
}

#[library_benchmark]
#[bench::run(setup_block())]
fn buffer_field_volatile(mut block: Box<[u8; 4096]>) -> f32 {
    let ptr = block.as_mut_ptr();
    unsafe {
        std::ptr::write_volatile(ptr.add(64) as *mut f32, black_box(3.5));
        black_box(std::ptr::read_volatile(ptr.add(128) as *const f32))
    }
}

#[library_benchmark]
fn record_scalar_flat() -> Sample {
    let s = black_box(Sample { id: 7, ok: true, x: 1.5, y: 2.5 });
    let mut buf = Vec::with_capacity(32);
    put_sample(&mut buf, &s);
    black_box(get_sample(&mut Rd(&buf)))
}

#[library_benchmark]
fn record_mixed_flat() -> (String, Vec<String>, bool, Option<f64>) {
    let mut buf = Vec::with_capacity(128);
    put_str(&mut buf, black_box("hello world"));
    buf.extend_from_slice(&2u32.to_le_bytes());
    put_str(&mut buf, "a");
    put_str(&mut buf, "bb");
    buf.push(1);
    buf.push(1);
    buf.extend_from_slice(&1.5f64.to_le_bytes());
    let mut r = Rd(&buf);
    let text = r.str();
    let count = r.u32() as usize;
    let tags = (0..count).map(|_| r.str()).collect();
    let pinned = r.u8() != 0;
    let has = r.u8() != 0;
    let score = r.f64();
    black_box((text, tags, pinned, if has { Some(score) } else { None }))
}

#[library_benchmark]
#[bench::run(setup_samples_100())]
fn record_list_100_flat(list: Vec<Sample>) -> Vec<Sample> {
    let mut buf = Vec::with_capacity(4096);
    for s in black_box(&list) {
        put_sample(&mut buf, s);
    }
    let mut r = Rd(&buf);
    black_box((0..100).map(|_| get_sample(&mut r)).collect())
}

#[library_benchmark]
#[bench::run(setup_ascii_1k())]
fn string_utf8_to_utf16_ascii_1k(s: String) -> Vec<u16> {
    black_box(black_box(s.as_str()).encode_utf16().collect())
}

#[library_benchmark]
#[bench::run(setup_nonascii_1k())]
fn string_utf8_to_utf16_nonascii_1k(s: String) -> Vec<u16> {
    black_box(black_box(s.as_str()).encode_utf16().collect())
}

library_benchmark_group!(
    name = rust_floors;
    benchmarks =
        call_rust_noinline,
        call_fn_ptr_indirect,
        service_direct_noinline,
        service_oncelock_dyn,
        service_atomic_ptr_acquire,
        service_atomic_ptr_relaxed,
        error_result_ok_code,
        error_result_err_code,
        error_result_err_string,
        buffer_field_volatile,
        record_scalar_flat,
        record_mixed_flat,
        record_list_100_flat,
        string_utf8_to_utf16_ascii_1k,
        string_utf8_to_utf16_nonascii_1k
);

main!(library_benchmark_groups = rust_floors);
