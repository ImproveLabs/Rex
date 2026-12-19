//! Apple floor benchmarks (Groups 1–10 and 12) ported to Divan.
//! Group 11 (Main actor) lives in `benches/main_actor.rs` because macOS requires
//! the process's main thread to run `CFRunLoopRun()`.
//!
//! Run directly: `cargo bench -p floors --bench floors`
//! Run with unified JSON + libmalloc allocation audit: `node floors/apple/run.mjs`
#![allow(clippy::missing_safety_doc)]

use divan::{black_box, Bencher};
use floors::*;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, OnceLock};

#[global_allocator]
static ALLOC: divan::AllocProfiler = divan::AllocProfiler::system();

fn main() {
    let _ = SERVICE.set(&ServiceImpl);
    CACHED_TABLE.store(&TABLE as *const Table as *mut Table, Ordering::Release);
    // Warm fixture initialization before timing starts.
    let _ = string_fixtures();
    divan::main();
}

// ================================================================================================
// Group 1: Sync call Rust -> Swift
// ================================================================================================

#[divan::bench(name = "call.empty-loop@apple/harness")]
fn g1_empty_loop(bencher: Bencher) {
    let mut i = 0usize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(i);
    });
}

#[divan::bench(name = "call.sync-add@apple/rust-noinline")]
fn g1_rust_noinline(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(rust_add(i, 40));
    });
}

#[divan::bench(name = "call.sync-noop@apple/direct-bl")]
fn g1_direct_noop(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_noop() });
}

#[divan::bench(name = "call.sync-add@apple/direct-bl")]
fn g1_direct_add(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_add(i, 40)) };
    });
}

#[divan::bench(name = "call.sync-add@apple/direct-bl-blackbox")]
fn g1_direct_add_bb(bencher: Bencher) {
    bencher.bench_local(|| unsafe { black_box(fl_add(black_box(2), black_box(40))) });
}

#[divan::bench(name = "call.sync-noop@apple/fn-ptr-blr")]
fn g1_fn_ptr_noop(bencher: Bencher) {
    let noop: unsafe extern "C" fn() = black_box(fl_noop);
    bencher.bench_local(|| unsafe { noop() });
}

#[divan::bench(name = "call.sync-add@apple/fn-ptr-blr")]
fn g1_fn_ptr_add(bencher: Bencher) {
    let add: unsafe extern "C" fn(i32, i32) -> i32 = black_box(fl_add);
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(add(i, 40)) };
    });
}

#[divan::bench(name = "call.sync-add@apple/vtable-load")]
fn g1_vtable_add(bencher: Bencher) {
    let add: unsafe extern "C" fn(i32, i32) -> i32 = black_box(fl_add);
    let table = [add];
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe {
            let f = black_box(&table)[0];
            black_box(f(i, 40));
        }
    });
}

#[divan::bench(name = "call.sync-add@apple/rexc-shape-err-check")]
fn g1_rexc_shape(bencher: Bencher) {
    let shaped: unsafe extern "C" fn(*const c_void, i32, i32, *mut FlStr) -> i32 = black_box(fl_add_rexc_shape);
    let module = unsafe { fl_module() };
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe {
            let mut err = FlStr { ptr: std::ptr::null(), len: 0 };
            let v = shaped(module, i, 40, &mut err);
            if !black_box(err.ptr).is_null() {
                panic!();
            }
            black_box(v);
        }
    });
}

// ================================================================================================
// Group 2: Property get (Bool)
// ================================================================================================

#[divan::bench(name = "property.get-bool@apple/var-guaranteed-ref")]
fn g2_var_guaranteed(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe { black_box(fl_ready_var(black_box(m))) });
}

#[divan::bench(name = "property.get-bool@apple/exclusivity-unchecked")]
fn g2_exclusivity_unchecked(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe { black_box(fl_ready_unchecked(black_box(m))) });
}

#[divan::bench(name = "property.get-bool@apple/let-constant")]
fn g2_let_constant(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe { black_box(fl_ready_let(black_box(m))) });
}

#[divan::bench(name = "property.get-bool@apple/var-take-unretained")]
fn g2_var_take_unretained(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe { black_box(fl_ready_retained(black_box(m))) });
}

#[divan::bench(name = "property.get-bool@apple/static-let-shared")]
fn g2_static_let_shared(bencher: Bencher) {
    bencher.bench_local(|| unsafe { black_box(fl_ready_static()) });
}

#[divan::bench(name = "property.get-bool@apple/fn-ptr-var")]
fn g2_fn_ptr_var(bencher: Bencher) {
    let m = unsafe { fl_module() };
    let f: unsafe extern "C" fn(Ctx) -> bool = black_box(fl_ready_var);
    bencher.bench_local(|| unsafe { black_box(f(black_box(m))) });
}

// ================================================================================================
// Group 3: Strings (4 payloads x 21 mechanisms)
// ================================================================================================

macro_rules! string_benches {
    ($mod_name:ident, $idx:expr, $key:literal) => {
        mod $mod_name {
            use super::*;

            #[divan::bench(name = concat!("string.in-", $key, "@apple/decoding-utf8"))]
            fn in_decoding(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_decoding(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/uninit-memcpy"))]
            fn in_uninit(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_uninit(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/validating-utf8"))]
            fn in_validating(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_validating(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/unchecked-spi"))]
            fn in_unchecked(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_unchecked(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/unchecked-spi-ascii-hint"))]
            fn in_unchecked_ascii(bencher: Bencher) {
                let fx = string_fixture($idx);
                bencher.bench_local(|| unsafe {
                    let s = black_box(fx.text.as_str());
                    fl_s_unchecked_ascii(s.as_ptr(), s.len() as isize, s.is_ascii());
                });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/cstring-premade"))]
            fn in_cstring(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.cstring.as_ptr();
                bencher.bench_local(|| unsafe { fl_s_cstring(black_box(p)) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/nsstring-nocopy-lazy"))]
            fn in_ns_nocopy(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_ns_nocopy(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/nsstring-nocopy-used"))]
            fn in_ns_nocopy_used(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_ns_nocopy_used(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/malloc-memcpy-ref"))]
            fn in_memcpy_ref(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_memcpy_ref(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/expo-layout"))]
            fn in_expo(bencher: Bencher) {
                let fx = string_fixture($idx);
                let mut units: Vec<u16> = Vec::with_capacity(2048);
                bencher.bench_local(|| unsafe {
                    let s = black_box(fx.text.as_str());
                    if s.is_ascii() {
                        fl_s_expo(s.as_ptr() as *const c_void, s.len() as isize);
                    } else {
                        units.clear();
                        units.extend(s.encode_utf16());
                        fl_s_expo(units.as_ptr() as *const c_void, -(units.len() as isize));
                    }
                });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/utf16-premade-decoding"))]
            fn in_utf16_decoding(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.utf16.as_ptr();
                let n = fx.utf16.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_expo(black_box(p) as *const c_void, -n) });
            }

            #[divan::bench(name = concat!("string.in-", $key, "@apple/utf16-premade-foundation"))]
            fn in_utf16_foundation(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.utf16.as_ptr();
                let n = fx.utf16.len() as isize;
                bencher.bench_local(|| unsafe { fl_s_utf16_foundation(black_box(p), n) });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/with-utf8-borrow"))]
            fn out_borrow(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe { fl_s_with_utf8(native, o, borrow_bytes) });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/with-utf8-unchecked"))]
            fn out_unchecked(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_s_with_utf8(native, o, take_string_unchecked);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/with-utf8-validated"))]
            fn out_validated(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_s_with_utf8(native, o, take_string_validated);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/swift-malloc-adopt"))]
            fn out_swift_malloc(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                bencher.bench_local(|| unsafe {
                    let mut len = 0isize;
                    let m = fl_s_malloc(native, &mut len);
                    black_box(String::from_raw_parts(m, len as usize, len.max(1) as usize));
                });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/utf8cstring"))]
            fn out_utf8cstring(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_s_utf8cstring(native, o, take_string_unchecked);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/nsstring-bridged-copy"))]
            fn out_bridged(bencher: Bencher) {
                let fx = string_fixture($idx);
                let bridged = fx.bridged_slot as Ctx;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_s_with_utf8_copy(bridged, o, take_string_unchecked);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("string.out-", $key, "@apple/expo-layout"))]
            fn out_expo(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut ebuf: Vec<u8> = vec![0; 8192];
                bencher.bench_local(|| unsafe {
                    let k = fl_s_expo_out(native, ebuf.as_mut_ptr() as Ctx, ebuf.len() as isize);
                    let s = if k >= 0 {
                        String::from_utf8_unchecked(ebuf[..k as usize].to_vec())
                    } else {
                        let u = std::slice::from_raw_parts(ebuf.as_ptr() as *const u16, (-k) as usize);
                        String::from_utf16(u).unwrap()
                    };
                    black_box(s);
                });
            }

            #[divan::bench(name = concat!("string.echo-", $key, "@apple/decoding-with-utf8"))]
            fn echo_decoding(bencher: Bencher) {
                let fx = string_fixture($idx);
                let p = fx.text.as_ptr();
                let n = fx.text.len() as isize;
                let mut out: Option<String> = None;
                let o = &mut out as *mut Option<String> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_s_echo(black_box(p), n, o, take_string_unchecked);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("string.echo-", $key, "@apple/expo-layout"))]
            fn echo_expo(bencher: Bencher) {
                let fx = string_fixture($idx);
                let native = fx.native_slot as Ctx;
                let mut units: Vec<u16> = Vec::with_capacity(2048);
                let mut ebuf: Vec<u8> = vec![0; 8192];
                bencher.bench_local(|| unsafe {
                    let s = black_box(fx.text.as_str());
                    if s.is_ascii() {
                        fl_s_expo(s.as_ptr() as *const c_void, s.len() as isize);
                    } else {
                        units.clear();
                        units.extend(s.encode_utf16());
                        fl_s_expo(units.as_ptr() as *const c_void, -(units.len() as isize));
                    }
                    let k = fl_s_expo_out(native, ebuf.as_mut_ptr() as Ctx, ebuf.len() as isize);
                    let r = if k >= 0 {
                        String::from_utf8_unchecked(ebuf[..k as usize].to_vec())
                    } else {
                        String::from_utf16(std::slice::from_raw_parts(ebuf.as_ptr() as *const u16, (-k) as usize))
                            .unwrap()
                    };
                    black_box(r);
                });
            }
        }
    };
}

string_benches!(g3_ascii16, 0, "ascii-16");
string_benches!(g3_nonascii16, 1, "nonascii-16");
string_benches!(g3_ascii1k, 2, "ascii-1k");
string_benches!(g3_nonascii1k, 3, "nonascii-1k");

// ================================================================================================
// Group 4: Bytes (3 sizes x 8 mechanisms)
// ================================================================================================

macro_rules! bytes_benches {
    ($mod_name:ident, $size:expr, $key:literal) => {
        mod $mod_name {
            use super::*;

            #[divan::bench(name = concat!("bytes.in-", $key, "@apple/data-copy"))]
            fn in_data_copy(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let p = v.as_ptr();
                let n = $size as isize;
                bencher.bench_local(|| unsafe { fl_d_copy(black_box(p), n) });
            }

            #[divan::bench(name = concat!("bytes.in-", $key, "@apple/data-nocopy"))]
            fn in_data_nocopy(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let p = v.as_ptr();
                let n = $size as isize;
                bencher.bench_local(|| unsafe { fl_d_nocopy(black_box(p), n) });
            }

            #[divan::bench(name = concat!("bytes.in-", $key, "@apple/uint8-array"))]
            fn in_uint8_array(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let p = v.as_ptr();
                let n = $size as isize;
                bencher.bench_local(|| unsafe { fl_d_array(black_box(p), n) });
            }

            #[divan::bench(name = concat!("bytes.in-", $key, "@apple/malloc-memcpy-ref"))]
            fn in_memcpy_ref(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let p = v.as_ptr();
                let n = $size as isize;
                bencher.bench_local(|| unsafe { fl_s_memcpy_ref(black_box(p), n) });
            }

            #[divan::bench(name = concat!("bytes.out-", $key, "@apple/with-unsafe-bytes-borrow"))]
            fn out_borrow(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let slot = unsafe { fl_d_make(v.as_ptr(), $size as isize) };
                let mut out: Option<Vec<u8>> = None;
                let o = &mut out as *mut Option<Vec<u8>> as Ctx;
                bencher.bench_local(|| unsafe { fl_d_with(slot, o, borrow_bytes) });
            }

            #[divan::bench(name = concat!("bytes.out-", $key, "@apple/with-unsafe-bytes-vec"))]
            fn out_vec(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let slot = unsafe { fl_d_make(v.as_ptr(), $size as isize) };
                let mut out: Option<Vec<u8>> = None;
                let o = &mut out as *mut Option<Vec<u8>> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_d_with(slot, o, take_vec);
                    black_box(out.take());
                });
            }

            #[divan::bench(name = concat!("bytes.out-", $key, "@apple/swift-malloc-adopt"))]
            fn out_swift_malloc(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let slot = unsafe { fl_d_make(v.as_ptr(), $size as isize) };
                bencher.bench_local(|| unsafe {
                    let mut len = 0isize;
                    let m = fl_d_malloc(slot, &mut len);
                    black_box(Vec::from_raw_parts(m, len as usize, len.max(1) as usize));
                });
            }

            #[divan::bench(name = concat!("bytes.echo-", $key, "@apple/data-copy-vec"))]
            fn echo_data(bencher: Bencher) {
                let v: Vec<u8> = (0..$size).map(|i| i as u8).collect();
                let p = v.as_ptr();
                let n = $size as isize;
                let mut out: Option<Vec<u8>> = None;
                let o = &mut out as *mut Option<Vec<u8>> as Ctx;
                bencher.bench_local(|| unsafe {
                    fl_d_echo(black_box(p), n, o, take_vec);
                    black_box(out.take());
                });
            }
        }
    };
}

bytes_benches!(g4_16, 16usize, "16");
bytes_benches!(g4_1k, 1024usize, "1k");
bytes_benches!(g4_64k, 65536usize, "64k");

// ================================================================================================
// Group 5: Records
// ================================================================================================

#[divan::bench(name = "record.in-mixed@apple/repr-c-views")]
fn g5_clip_view_in(bencher: Bencher) {
    let item = sample_clip_item();
    bencher.bench_local(|| unsafe {
        let mut tags = [FlStr { ptr: std::ptr::null(), len: 0 }; 8];
        let v = clip_view(black_box(&item), &mut tags);
        fl_rec_view_in(&v);
    });
}

#[divan::bench(name = "record.round-trip@apple/repr-c-views")]
fn g5_clip_view_rt(bencher: Bencher) {
    let item = sample_clip_item();
    let mut out: Option<ClipItem> = None;
    let o = &mut out as *mut Option<ClipItem> as Ctx;
    bencher.bench_local(|| unsafe {
        let mut tags = [FlStr { ptr: std::ptr::null(), len: 0 }; 8];
        let v = clip_view(black_box(&item), &mut tags);
        fl_rec_view_rt(&v, o, take_item);
        black_box(out.take());
    });
}

#[divan::bench(name = "record.round-trip@apple/flat-buffer")]
fn g5_clip_flat_rt(bencher: Bencher) {
    let item = sample_clip_item();
    let mut inbuf: Vec<u8> = Vec::with_capacity(4096);
    let mut outbuf = vec![0u8; 4096];
    bencher.bench_local(|| {
        black_box(flat_clip_rt(black_box(&item), &mut inbuf, &mut outbuf));
    });
}

#[divan::bench(name = "record.scalar@apple/by-pointer")]
fn g5_scalar_ptr(bencher: Bencher) {
    let s = FlSample { id: 7, ok: true, x: 1.5, y: 2.5 };
    bencher.bench_local(|| unsafe {
        let mut o = FlSample::default();
        fl_sample_ptr(black_box(&s), &mut o);
        black_box(o);
    });
}

#[divan::bench(name = "record.scalar@apple/by-value-memory")]
fn g5_scalar_val(bencher: Bencher) {
    let s = FlSample { id: 7, ok: true, x: 1.5, y: 2.5 };
    bencher.bench_local(|| unsafe { black_box(fl_sample_val(black_box(s))) });
}

#[divan::bench(name = "record.scalar-hfa@apple/by-value-registers")]
fn g5_scalar_hfa(bencher: Bencher) {
    bencher.bench_local(|| unsafe { black_box(fl_point_val(black_box(FlPoint { x: 1.0, y: 2.0 }))) });
}

#[divan::bench(name = "record.scalar@apple/flat-buffer")]
fn g5_scalar_flat(bencher: Bencher) {
    let s = FlSample { id: 7, ok: true, x: 1.5, y: 2.5 };
    let mut sbuf: Vec<u8> = Vec::with_capacity(64);
    let mut sout = [0u8; 64];
    bencher.bench_local(|| unsafe {
        sbuf.clear();
        put_sample(&mut sbuf, black_box(&s));
        fl_sample_flat(sbuf.as_ptr(), sout.as_mut_ptr());
        black_box(get_sample(&mut Rd(&sout)));
    });
}

#[divan::bench(name = "record.list-100@apple/swift-array-memcpy")]
fn g5_list_array(bencher: Bencher) {
    let list: Vec<FlSample> = (0..100).map(|i| FlSample { id: i, ok: i % 2 == 0, x: i as f64, y: 1.0 }).collect();
    let mut lout: Option<Vec<FlSample>> = None;
    let lo = &mut lout as *mut Option<Vec<FlSample>> as Ctx;
    bencher.bench_local(|| unsafe {
        fl_list_array(black_box(list.as_ptr()), 100, lo, take_samples);
        black_box(lout.take());
    });
}

#[divan::bench(name = "record.list-100@apple/in-place-vec")]
fn g5_list_inplace(bencher: Bencher) {
    let list: Vec<FlSample> = (0..100).map(|i| FlSample { id: i, ok: i % 2 == 0, x: i as f64, y: 1.0 }).collect();
    bencher.bench_local(|| unsafe {
        let mut v: Vec<FlSample> = Vec::with_capacity(100);
        fl_list_inplace(black_box(list.as_ptr()), 100, v.as_mut_ptr());
        v.set_len(100);
        black_box(v);
    });
}

#[divan::bench(name = "record.list-100@apple/flat-buffer")]
fn g5_list_flat(bencher: Bencher) {
    let list: Vec<FlSample> = (0..100).map(|i| FlSample { id: i, ok: i % 2 == 0, x: i as f64, y: 1.0 }).collect();
    let mut lbuf: Vec<u8> = Vec::with_capacity(4096);
    let mut lobuf = vec![0u8; 4096];
    bencher.bench_local(|| unsafe {
        lbuf.clear();
        for s in black_box(&list) {
            put_sample(&mut lbuf, s);
        }
        fl_list_flat(lbuf.as_ptr(), 100, lobuf.as_mut_ptr());
        let mut r = Rd(&lobuf);
        let v: Vec<FlSample> = (0..100).map(|_| get_sample(&mut r)).collect();
        black_box(v);
    });
}

// ================================================================================================
// Group 6: Async (wakes, Swift concurrency parts, end-to-end)
// ================================================================================================

fn bench_pingpong(bencher: Bencher, a: Arc<dyn SyncEvent>, b: Arc<dyn SyncEvent>) {
    let stop = Arc::new(AtomicBool::new(false));
    let (a2, b2, stop2) = (a.clone(), b.clone(), stop.clone());
    a.register();
    let helper = std::thread::spawn(move || {
        b2.register();
        loop {
            b2.wait();
            if stop2.load(Ordering::Acquire) {
                return;
            }
            a2.signal();
        }
    });
    // One iteration = 2 one-way wakes (RTT/2 divided by 2 in aggregator metadata).
    bencher.bench_local(|| {
        b.signal();
        a.wait();
    });
    stop.store(true, Ordering::Release);
    b.signal();
    helper.join().unwrap();
}

#[divan::bench(name = "async.wake@apple/spin")]
fn g6a_wake_spin(bencher: Bencher) {
    bench_pingpong(bencher, Arc::new(Spin(AtomicU32::new(0))), Arc::new(Spin(AtomicU32::new(0))));
}

#[divan::bench(name = "async.wake@apple/ulock")]
fn g6a_wake_ulock(bencher: Bencher) {
    bench_pingpong(bencher, Arc::new(Ulock(AtomicU32::new(0), false)), Arc::new(Ulock(AtomicU32::new(0), false)));
}

#[divan::bench(name = "async.wake@apple/os-sync-wait")]
fn g6a_wake_os_sync(bencher: Bencher) {
    bench_pingpong(bencher, Arc::new(Ulock(AtomicU32::new(0), true)), Arc::new(Ulock(AtomicU32::new(0), true)));
}

#[divan::bench(name = "async.wake@apple/thread-park")]
fn g6a_wake_park(bencher: Bencher) {
    bench_pingpong(
        bencher,
        Arc::new(Park(AtomicBool::new(false), OnceLock::new())),
        Arc::new(Park(AtomicBool::new(false), OnceLock::new())),
    );
}

#[divan::bench(name = "async.wake@apple/mutex-condvar")]
fn g6a_wake_cv(bencher: Bencher) {
    bench_pingpong(
        bencher,
        Arc::new(Cv(Mutex::new(false), Condvar::new())),
        Arc::new(Cv(Mutex::new(false), Condvar::new())),
    );
}

#[divan::bench(name = "async.wake@apple/dispatch-semaphore")]
fn g6a_wake_sem(bencher: Bencher) {
    bench_pingpong(
        bencher,
        Arc::new(Sem(unsafe { dispatch_semaphore_create(0) } as usize)),
        Arc::new(Sem(unsafe { dispatch_semaphore_create(0) } as usize)),
    );
}

// 6b: Swift concurrency parts (each call executes 10,000 inner ops; scaled by 10_000 in runner)
#[divan::bench(name = "async.spawn-10k@apple/task", sample_count = 15, sample_size = 1)]
fn g6b_spawn_task(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_spawn_many(10_000, false) });
}

#[divan::bench(name = "async.spawn-10k@apple/task-detached", sample_count = 15, sample_size = 1)]
fn g6b_spawn_detached(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_spawn_many(10_000, true) });
}

#[divan::bench(name = "async.spawn-10k@apple/task-immediate", sample_count = 15, sample_size = 1)]
fn g6b_spawn_immediate(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_immediate_many(10_000) });
}

#[divan::bench(name = "async.spawn-10k@apple/task-immediate-nocapture", sample_count = 15, sample_size = 1)]
fn g6b_spawn_immediate_nocapture(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_immediate_many_nocapture(10_000) });
}

#[divan::bench(name = "async.continuation-sync@apple/unsafe", sample_count = 15, sample_size = 1)]
fn g6b_cont_unsafe(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_continuation_loop(10_000, false) });
}

#[divan::bench(name = "async.continuation-sync@apple/checked", sample_count = 15, sample_size = 1)]
fn g6b_cont_checked(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_continuation_loop(10_000, true) });
}

#[divan::bench(name = "async.await-no-suspend@apple/inline", sample_count = 15, sample_size = 1)]
fn g6b_await_inline(bencher: Bencher) {
    bencher.bench_local(|| unsafe { black_box(fl_await_loop(10_000)) });
}

#[divan::bench(name = "async.resume-foreign@apple/unsafe-continuation", sample_count = 10, sample_size = 1)]
fn g6b_resume_foreign(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_resume_pingpong(10_000) });
}

// 6c: End-to-end async calls
macro_rules! async_e2e_benches {
    ($mod_name:ident, $op:literal, $mech:literal, $start:expr) => {
        mod $mod_name {
            use super::*;

            #[divan::bench(name = concat!("async.", $op, "@apple/", $mech, "-spin"))]
            fn spin(bencher: Bencher) {
                let w = Waiter::new();
                let start: Start = $start;
                bencher.bench_local(|| unsafe {
                    start(w.ctx(), done_spin);
                    black_box(w.wait_spin());
                });
            }

            #[divan::bench(name = concat!("async.", $op, "@apple/", $mech, "-ulock"))]
            fn ulock(bencher: Bencher) {
                let w = Waiter::new();
                let start: Start = $start;
                bencher.bench_local(|| unsafe {
                    start(w.ctx(), done_ulock);
                    black_box(w.wait_ulock());
                });
            }

            #[divan::bench(name = concat!("async.", $op, "@apple/", $mech, "-park"))]
            fn park(bencher: Bencher) {
                let w = Waiter::new();
                let start: Start = $start;
                bencher.bench_local(|| unsafe {
                    start(w.ctx(), done_park);
                    black_box(w.wait_park());
                });
            }
        }
    };
}

async_e2e_benches!(g6c_task_immediate, "no-suspend", "task-immediate", fl_task_immediate);
async_e2e_benches!(g6c_task, "suspend", "task", fl_task);
async_e2e_benches!(g6c_task_detached, "suspend", "task-detached", fl_task_detached);
async_e2e_benches!(g6c_task_immediate_yield, "suspend", "task-immediate-yield", fl_task_immediate_yield);
async_e2e_benches!(g6c_dispatch_global_swift, "suspend", "dispatch-global-swift", fl_dispatch_global);
async_e2e_benches!(g6c_dispatch_async_f_rust, "suspend", "dispatch-async-f-rust", rust_dispatch_global);

// ================================================================================================
// Group 7: Swift -> Rust closure (Int) -> Int (1000 ops per Swift loop call)
// ================================================================================================

#[divan::bench(name = "closure.int-to-int@apple/c-fn-ptr")]
fn g7_c_fn_ptr(bencher: Bencher) {
    let mut i = 0isize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_closure_loop(1000, i, std::ptr::null_mut(), step)) };
    });
}

#[divan::bench(name = "closure.int-to-int@apple/swift-closure-wrapper")]
fn g7_swift_closure(bencher: Bencher) {
    let b = unsafe { fl_closure_wrap(std::ptr::null_mut(), step) };
    let mut i = 0isize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_closure_wrapped_loop(b, 1000, i, false)) };
    });
}

#[divan::bench(name = "closure.int-to-int@apple/swift-throwing-wrapper")]
fn g7_swift_throwing(bencher: Bencher) {
    let b = unsafe { fl_closure_wrap(std::ptr::null_mut(), step) };
    let mut i = 0isize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_closure_wrapped_loop(b, 1000, i, true)) };
    });
}

#[divan::bench(name = "closure.int-to-int@apple/rust-fn-ptr-ref")]
fn g7_rust_ref(bencher: Bencher) {
    let f: unsafe extern "C" fn(Ctx, isize) -> isize = black_box(step);
    let mut i = 0isize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(f(std::ptr::null_mut(), i)) };
    });
}

// ================================================================================================
// Group 8: Events Swift -> one Rust subscriber (1000 ops per fl_emit call)
// ================================================================================================

#[divan::bench(name = "event.scalar@apple/plain-property")]
fn g8_plain(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 0) });
}

#[divan::bench(name = "event.scalar@apple/atomic-ptr")]
fn g8_atomic_ptr(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 1) });
}

#[divan::bench(name = "event.scalar@apple/mutex-list")]
fn g8_mutex_list(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 2) });
}

#[divan::bench(name = "event.string@apple/view-borrow")]
fn g8_string_borrow(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    EVENT_OWNED.store(false, Ordering::Relaxed);
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 3) });
}

#[divan::bench(name = "event.string@apple/view-owned")]
fn g8_string_owned(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    EVENT_OWNED.store(true, Ordering::Relaxed);
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 3) });
}

#[divan::bench(name = "event.string@apple/flat-buffer")]
fn g8_string_flat(bencher: Bencher) {
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    bencher.bench_local(|| unsafe { fl_emit(hub, 1000, 4) });
}

// ================================================================================================
// Group 9: SharedRef (platform object)
// ================================================================================================

#[divan::bench(name = "object.pass-and-drop@apple/swift-release-thunk")]
fn g9_pass_and_drop(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe {
        let p = fl_ref_token(m);
        fl_ref_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop@apple/swift-thunks")]
fn g9_clone_drop_thunks(bencher: Bencher) {
    let p = unsafe { fl_ref_token(fl_module()) };
    bencher.bench_local(|| unsafe {
        fl_ref_retain(black_box(p));
        fl_ref_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop@apple/swift-retain-release")]
fn g9_clone_drop_swift(bencher: Bencher) {
    let p = unsafe { fl_ref_token(fl_module()) };
    bencher.bench_local(|| unsafe {
        swift_retain(black_box(p));
        swift_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop@apple/objc-retain-release")]
fn g9_clone_drop_objc(bencher: Bencher) {
    let p = unsafe { fl_ref_token(fl_module()) };
    bencher.bench_local(|| unsafe {
        objc_retain(black_box(p));
        objc_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop-weak@apple/swift-retain-release")]
fn g9_clone_drop_weak_swift(bencher: Bencher) {
    let weak = unsafe { fl_ref_weakly_held() };
    bencher.bench_local(|| unsafe {
        swift_retain(black_box(weak));
        swift_release(black_box(weak));
    });
}

#[divan::bench(name = "object.clone-drop-weak@apple/objc-retain-release")]
fn g9_clone_drop_weak_objc(bencher: Bencher) {
    let weak = unsafe { fl_ref_weakly_held() };
    bencher.bench_local(|| unsafe {
        objc_retain(black_box(weak));
        objc_release(black_box(weak));
    });
}

#[divan::bench(name = "object.lend-call@apple/guaranteed-ref")]
fn g9_lend_guaranteed(bencher: Bencher) {
    let p = unsafe { fl_ref_token(fl_module()) };
    bencher.bench_local(|| unsafe { black_box(fl_ref_use_guaranteed(black_box(p))) });
}

#[divan::bench(name = "object.lend-call@apple/take-unretained")]
fn g9_lend_unretained(bencher: Bencher) {
    let p = unsafe { fl_ref_token(fl_module()) };
    bencher.bench_local(|| unsafe { black_box(fl_ref_use_unretained(black_box(p))) });
}

#[divan::bench(name = "object.pass-and-take@apple/take-retained")]
fn g9_pass_and_take(bencher: Bencher) {
    let m = unsafe { fl_module() };
    bencher.bench_local(|| unsafe {
        let q = fl_ref_token(m);
        fl_ref_take(black_box(q));
    });
}

#[divan::bench(name = "object.alloc-drop@apple/new-token")]
fn g9_alloc_drop(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let q = fl_ref_new();
        fl_ref_release(black_box(q));
    });
}

fn shared_token_addr() -> usize {
    static ADDR: OnceLock<usize> = OnceLock::new();
    *ADDR.get_or_init(|| unsafe { fl_ref_token(fl_module()) as usize })
}

#[divan::bench(name = "object.clone-drop-contended-1t@apple/swift-retain-release", threads = [1])]
fn g9_contended_1t(bencher: Bencher) {
    let addr = shared_token_addr();
    bencher.bench(|| unsafe {
        let p = addr as Ctx;
        swift_retain(black_box(p));
        swift_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop-contended-2t@apple/swift-retain-release", threads = [2])]
fn g9_contended_2t(bencher: Bencher) {
    let addr = shared_token_addr();
    bencher.bench(|| unsafe {
        let p = addr as Ctx;
        swift_retain(black_box(p));
        swift_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop-contended-4t@apple/swift-retain-release", threads = [4])]
fn g9_contended_4t(bencher: Bencher) {
    let addr = shared_token_addr();
    bencher.bench(|| unsafe {
        let p = addr as Ctx;
        swift_retain(black_box(p));
        swift_release(black_box(p));
    });
}

#[divan::bench(name = "object.clone-drop-contended-8t@apple/swift-retain-release", threads = [8])]
fn g9_contended_8t(bencher: Bencher) {
    let addr = shared_token_addr();
    bencher.bench(|| unsafe {
        let p = addr as Ctx;
        swift_retain(black_box(p));
        swift_release(black_box(p));
    });
}

// ================================================================================================
// Group 10: Shared memory / buffers
// ================================================================================================

const MB: usize = 1 << 20;

#[divan::bench(name = "buffer.field-rust@apple/volatile")]
fn g10_field_rust(bencher: Bencher) {
    let block = unsafe { calloc(1, 4096) } as *mut u8;
    let mut i = 0usize;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe {
            std::ptr::write_volatile(block.add(64) as *mut f32, i as f32);
            black_box(std::ptr::read_volatile(block.add(128) as *const f32));
        }
    });
    unsafe { free(block as Ctx) };
}

#[divan::bench(name = "buffer.field-platform@apple/raw-ptr")]
fn g10_field_swift(bencher: Bencher) {
    let block = unsafe { calloc(1, 4096) } as *mut u8;
    bencher.bench_local(|| unsafe { black_box(fl_buf_loop(black_box(block), 1000)) });
    unsafe { free(block as Ctx) };
}

#[divan::bench(name = "buffer.shared-block-1m@apple/malloc")]
fn g10_malloc(bencher: Bencher) {
    bencher.bench_local(|| unsafe { free(black_box(malloc(MB))) });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/malloc-touch")]
fn g10_malloc_touch(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let p = malloc(MB) as *mut u64;
        std::ptr::write_volatile(p, 1);
        free(black_box(p as Ctx));
    });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/calloc")]
fn g10_calloc(bencher: Bencher) {
    bencher.bench_local(|| unsafe { free(black_box(calloc(1, MB))) });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/posix-memalign-16k")]
fn g10_posix_memalign(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let mut p = std::ptr::null_mut();
        posix_memalign(&mut p, 16384, MB);
        free(black_box(p));
    });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/mmap")]
fn g10_mmap(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let p = mmap(std::ptr::null_mut(), MB, 3, 0x1002, -1, 0);
        munmap(black_box(p), MB);
    });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/mmap-touch")]
fn g10_mmap_touch(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let p = mmap(std::ptr::null_mut(), MB, 3, 0x1002, -1, 0);
        std::ptr::write_volatile(p as *mut u64, 1);
        munmap(black_box(p), MB);
    });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/vm-allocate")]
fn g10_vm_allocate(bencher: Bencher) {
    bencher.bench_local(|| unsafe {
        let mut a = 0usize;
        vm_allocate(mach_task_self_, &mut a, MB, 1);
        vm_deallocate(mach_task_self_, black_box(a), MB);
    });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/swift-raw-alloc")]
fn g10_swift_alloc(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_buf_alloc_swift(MB as isize, false) });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/swift-raw-alloc-touch")]
fn g10_swift_alloc_touch(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_buf_alloc_swift(MB as isize, true) });
}

#[divan::bench(name = "buffer.shared-block-1m@apple/swift-data-zeroed")]
fn g10_swift_data(bencher: Bencher) {
    bencher.bench_local(|| unsafe { fl_buf_data(MB as isize) });
}

// ================================================================================================
// Group 12: Rust-only services and errors across the boundary
// ================================================================================================

#[divan::bench(name = "service.lookup@apple/direct-noinline-ref")]
fn g12_direct_service(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(ServiceImpl.call(i));
    });
}

#[divan::bench(name = "service.lookup@apple/oncelock-dyn")]
fn g12_oncelock_dyn(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(black_box(&SERVICE).get().unwrap().call(i));
    });
}

#[divan::bench(name = "load.module-lookup@apple/atomic-ptr-acquire")]
fn g12_atomic_acquire(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe {
            let t = black_box(&CACHED_TABLE).load(Ordering::Acquire);
            if t.is_null() {
                panic!();
            }
            black_box(((*t).add)(i, 40));
        }
    });
}

#[divan::bench(name = "load.module-lookup@apple/atomic-ptr-relaxed")]
fn g12_atomic_relaxed(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe {
            let t = black_box(&CACHED_TABLE).load(Ordering::Relaxed);
            if t.is_null() {
                panic!();
            }
            black_box(((*t).add)(i, 40));
        }
    });
}

#[divan::bench(name = "error.rust-result@apple/ok-code")]
fn g12_result_ok(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(result_code(black_box(false), i)).ok();
    });
}

#[divan::bench(name = "error.rust-result@apple/err-code")]
fn g12_result_err_code(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        black_box(result_code(black_box(true), i)).ok();
    });
}

#[divan::bench(name = "error.rust-result@apple/err-string")]
fn g12_result_err_string(bencher: Bencher) {
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        let _ = black_box(result_string(black_box(true), i));
    });
}

#[divan::bench(name = "error.throw@apple/code-ok")]
fn g12_swift_code_ok(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_code(black_box(false), i, &mut code)) };
    });
}

#[divan::bench(name = "error.throw@apple/code-err")]
fn g12_swift_code_err(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_code(black_box(true), i, &mut code)) };
    });
}

#[divan::bench(name = "error.throw@apple/typed-throws-ok")]
fn g12_swift_typed_ok(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_typed(black_box(false), i, &mut code)) };
    });
}

#[divan::bench(name = "error.throw@apple/typed-throws-err")]
fn g12_swift_typed_err(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_typed(black_box(true), i, &mut code)) };
    });
}

#[divan::bench(name = "error.throw@apple/untyped-throws-ok")]
fn g12_swift_untyped_ok(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_untyped(black_box(false), i, &mut code)) };
    });
}

#[divan::bench(name = "error.throw@apple/untyped-throws-err")]
fn g12_swift_untyped_err(bencher: Bencher) {
    let mut code = 0i32;
    let mut i = 0i32;
    bencher.bench_local(|| {
        i = i.wrapping_add(1);
        unsafe { black_box(fl_err_untyped(black_box(true), i, &mut code)) };
    });
}
