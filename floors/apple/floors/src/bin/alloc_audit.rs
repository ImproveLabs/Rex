//! Untimed `libmalloc` allocation audit for every Apple floor case (Rust + Swift combined).
//! Divan's `AllocProfiler` counts Rust `#[global_allocator]` allocations only; this companion
//! binary intercepts macOS `malloc_logger` to capture Swift/Objective-C allocations too, and
//! emits per-case `ops_per_iter` divisors for batched Divan cases.
#![allow(clippy::missing_safety_doc)]

use floors::*;
use std::ffi::c_void;
use std::hint::black_box;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, OnceLock};

struct Entry {
    id: String,
    ops_per_iter: usize,
    allocs_per_op: f64,
    alloc_bytes_per_op: f64,
}

fn record(out: &mut Vec<Entry>, id: impl Into<String>, ops_per_iter: usize, iters: usize, f: impl FnMut(usize)) {
    let (allocs_per_op, alloc_bytes_per_op) = measure_allocs(iters, ops_per_iter, f);
    out.push(Entry { id: id.into(), ops_per_iter, allocs_per_op, alloc_bytes_per_op });
}

fn audit_pingpong(out: &mut Vec<Entry>, id: &str, a: Arc<dyn SyncEvent>, b: Arc<dyn SyncEvent>) {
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
    record(out, id, 2, 200, |_| {
        b.signal();
        a.wait();
    });
    stop.store(true, Ordering::Release);
    b.signal();
    helper.join().unwrap();
}

fn audit_all() -> Vec<Entry> {
    let mut out = Vec::new();
    let _ = SERVICE.set(&ServiceImpl);
    CACHED_TABLE.store(&TABLE as *const Table as *mut Table, Ordering::Release);
    let m = unsafe { fl_module() };

    // Group 1
    let noop: unsafe extern "C" fn() = black_box(fl_noop);
    let add: unsafe extern "C" fn(i32, i32) -> i32 = black_box(fl_add);
    let shaped: unsafe extern "C" fn(*const c_void, i32, i32, *mut FlStr) -> i32 = black_box(fl_add_rexc_shape);
    let table = [add];
    record(&mut out, "call.empty-loop@apple/harness", 1, 1000, |i| { black_box(i); });
    record(&mut out, "call.sync-add@apple/rust-noinline", 1, 1000, |i| { black_box(rust_add(i as i32, 40)); });
    record(&mut out, "call.sync-noop@apple/direct-bl", 1, 1000, |_| unsafe { fl_noop() });
    record(&mut out, "call.sync-add@apple/direct-bl", 1, 1000, |i| unsafe { black_box(fl_add(i as i32, 40)); });
    record(&mut out, "call.sync-add@apple/direct-bl-blackbox", 1, 1000, |_| unsafe { black_box(fl_add(black_box(2), black_box(40))); });
    record(&mut out, "call.sync-noop@apple/fn-ptr-blr", 1, 1000, |_| unsafe { noop() });
    record(&mut out, "call.sync-add@apple/fn-ptr-blr", 1, 1000, |i| unsafe { black_box(add(i as i32, 40)); });
    record(&mut out, "call.sync-add@apple/vtable-load", 1, 1000, |i| unsafe { black_box(black_box(&table)[0](i as i32, 40)); });
    record(&mut out, "call.sync-add@apple/rexc-shape-err-check", 1, 1000, |i| unsafe {
        let mut err = FlStr { ptr: std::ptr::null(), len: 0 };
        let v = shaped(m, i as i32, 40, &mut err);
        assert!(black_box(err.ptr).is_null());
        black_box(v);
    });

    // Group 2
    let ready_fn: unsafe extern "C" fn(Ctx) -> bool = black_box(fl_ready_var);
    record(&mut out, "property.get-bool@apple/var-guaranteed-ref", 1, 1000, |_| unsafe { black_box(fl_ready_var(black_box(m))); });
    record(&mut out, "property.get-bool@apple/exclusivity-unchecked", 1, 1000, |_| unsafe { black_box(fl_ready_unchecked(black_box(m))); });
    record(&mut out, "property.get-bool@apple/let-constant", 1, 1000, |_| unsafe { black_box(fl_ready_let(black_box(m))); });
    record(&mut out, "property.get-bool@apple/var-take-unretained", 1, 1000, |_| unsafe { black_box(fl_ready_retained(black_box(m))); });
    record(&mut out, "property.get-bool@apple/static-let-shared", 1, 1000, |_| unsafe { black_box(fl_ready_static()); });
    record(&mut out, "property.get-bool@apple/fn-ptr-var", 1, 1000, |_| unsafe { black_box(ready_fn(black_box(m))); });

    // Group 3: Strings
    let mut units: Vec<u16> = Vec::with_capacity(2048);
    let mut ebuf: Vec<u8> = vec![0; 8192];
    let mut sout: Option<String> = None;
    let so = &mut sout as *mut Option<String> as Ctx;
    for fx in string_fixtures() {
        let k = fx.key;
        let p = fx.text.as_ptr();
        let n = fx.text.len() as isize;
        let cp = fx.cstring.as_ptr();
        let u16p = fx.utf16.as_ptr();
        let u16n = fx.utf16.len() as isize;
        let native = fx.native_slot as Ctx;
        let bridged = fx.bridged_slot as Ctx;
        record(&mut out, format!("string.in-{k}@apple/decoding-utf8"), 1, 500, |_| unsafe { fl_s_decoding(p, n) });
        record(&mut out, format!("string.in-{k}@apple/uninit-memcpy"), 1, 500, |_| unsafe { fl_s_uninit(p, n) });
        record(&mut out, format!("string.in-{k}@apple/validating-utf8"), 1, 500, |_| unsafe { fl_s_validating(p, n) });
        record(&mut out, format!("string.in-{k}@apple/unchecked-spi"), 1, 500, |_| unsafe { fl_s_unchecked(p, n) });
        record(&mut out, format!("string.in-{k}@apple/unchecked-spi-ascii-hint"), 1, 500, |_| unsafe {
            let s = fx.text.as_str();
            fl_s_unchecked_ascii(s.as_ptr(), s.len() as isize, s.is_ascii());
        });
        record(&mut out, format!("string.in-{k}@apple/cstring-premade"), 1, 500, |_| unsafe { fl_s_cstring(cp) });
        record(&mut out, format!("string.in-{k}@apple/nsstring-nocopy-lazy"), 1, 500, |_| unsafe { fl_s_ns_nocopy(p, n) });
        record(&mut out, format!("string.in-{k}@apple/nsstring-nocopy-used"), 1, 500, |_| unsafe { fl_s_ns_nocopy_used(p, n) });
        record(&mut out, format!("string.in-{k}@apple/malloc-memcpy-ref"), 1, 500, |_| unsafe { fl_s_memcpy_ref(p, n) });
        record(&mut out, format!("string.in-{k}@apple/expo-layout"), 1, 500, |_| unsafe {
            let s = fx.text.as_str();
            if s.is_ascii() {
                fl_s_expo(s.as_ptr() as *const c_void, s.len() as isize);
            } else {
                units.clear();
                units.extend(s.encode_utf16());
                fl_s_expo(units.as_ptr() as *const c_void, -(units.len() as isize));
            }
        });
        record(&mut out, format!("string.in-{k}@apple/utf16-premade-decoding"), 1, 500, |_| unsafe {
            fl_s_expo(u16p as *const c_void, -u16n)
        });
        record(&mut out, format!("string.in-{k}@apple/utf16-premade-foundation"), 1, 500, |_| unsafe {
            fl_s_utf16_foundation(u16p, u16n)
        });
        record(&mut out, format!("string.out-{k}@apple/with-utf8-borrow"), 1, 500, |_| unsafe {
            fl_s_with_utf8(native, so, borrow_bytes)
        });
        record(&mut out, format!("string.out-{k}@apple/with-utf8-unchecked"), 1, 500, |_| unsafe {
            fl_s_with_utf8(native, so, take_string_unchecked);
            black_box(sout.take());
        });
        record(&mut out, format!("string.out-{k}@apple/with-utf8-validated"), 1, 500, |_| unsafe {
            fl_s_with_utf8(native, so, take_string_validated);
            black_box(sout.take());
        });
        record(&mut out, format!("string.out-{k}@apple/swift-malloc-adopt"), 1, 500, |_| unsafe {
            let mut len = 0isize;
            let mem = fl_s_malloc(native, &mut len);
            black_box(String::from_raw_parts(mem, len as usize, len.max(1) as usize));
        });
        record(&mut out, format!("string.out-{k}@apple/utf8cstring"), 1, 500, |_| unsafe {
            fl_s_utf8cstring(native, so, take_string_unchecked);
            black_box(sout.take());
        });
        record(&mut out, format!("string.out-{k}@apple/nsstring-bridged-copy"), 1, 500, |_| unsafe {
            fl_s_with_utf8_copy(bridged, so, take_string_unchecked);
            black_box(sout.take());
        });
        record(&mut out, format!("string.out-{k}@apple/expo-layout"), 1, 500, |_| unsafe {
            let rlen = fl_s_expo_out(native, ebuf.as_mut_ptr() as Ctx, ebuf.len() as isize);
            let s = if rlen >= 0 {
                String::from_utf8_unchecked(ebuf[..rlen as usize].to_vec())
            } else {
                String::from_utf16(std::slice::from_raw_parts(ebuf.as_ptr() as *const u16, (-rlen) as usize)).unwrap()
            };
            black_box(s);
        });
        record(&mut out, format!("string.echo-{k}@apple/decoding-with-utf8"), 1, 500, |_| unsafe {
            fl_s_echo(p, n, so, take_string_unchecked);
            black_box(sout.take());
        });
        record(&mut out, format!("string.echo-{k}@apple/expo-layout"), 1, 500, |_| unsafe {
            let s = fx.text.as_str();
            if s.is_ascii() {
                fl_s_expo(s.as_ptr() as *const c_void, s.len() as isize);
            } else {
                units.clear();
                units.extend(s.encode_utf16());
                fl_s_expo(units.as_ptr() as *const c_void, -(units.len() as isize));
            }
            let rlen = fl_s_expo_out(native, ebuf.as_mut_ptr() as Ctx, ebuf.len() as isize);
            let r = if rlen >= 0 {
                String::from_utf8_unchecked(ebuf[..rlen as usize].to_vec())
            } else {
                String::from_utf16(std::slice::from_raw_parts(ebuf.as_ptr() as *const u16, (-rlen) as usize)).unwrap()
            };
            black_box(r);
        });
    }

    // Group 4: Bytes
    let mut vout: Option<Vec<u8>> = None;
    let vo = &mut vout as *mut Option<Vec<u8>> as Ctx;
    for (size, key) in [(16usize, "16"), (1024, "1k"), (65536, "64k")] {
        let v: Vec<u8> = (0..size).map(|i| i as u8).collect();
        let p = v.as_ptr();
        let n = size as isize;
        let slot = unsafe { fl_d_make(p, n) };
        record(&mut out, format!("bytes.in-{key}@apple/data-copy"), 1, 200, |_| unsafe { fl_d_copy(p, n) });
        record(&mut out, format!("bytes.in-{key}@apple/data-nocopy"), 1, 200, |_| unsafe { fl_d_nocopy(p, n) });
        record(&mut out, format!("bytes.in-{key}@apple/uint8-array"), 1, 200, |_| unsafe { fl_d_array(p, n) });
        record(&mut out, format!("bytes.in-{key}@apple/malloc-memcpy-ref"), 1, 200, |_| unsafe { fl_s_memcpy_ref(p, n) });
        record(&mut out, format!("bytes.out-{key}@apple/with-unsafe-bytes-borrow"), 1, 200, |_| unsafe { fl_d_with(slot, vo, borrow_bytes) });
        record(&mut out, format!("bytes.out-{key}@apple/with-unsafe-bytes-vec"), 1, 200, |_| unsafe {
            fl_d_with(slot, vo, take_vec);
            black_box(vout.take());
        });
        record(&mut out, format!("bytes.out-{key}@apple/swift-malloc-adopt"), 1, 200, |_| unsafe {
            let mut len = 0isize;
            let mem = fl_d_malloc(slot, &mut len);
            black_box(Vec::from_raw_parts(mem, len as usize, len.max(1) as usize));
        });
        record(&mut out, format!("bytes.echo-{key}@apple/data-copy-vec"), 1, 200, |_| unsafe {
            fl_d_echo(p, n, vo, take_vec);
            black_box(vout.take());
        });
    }

    // Group 5: Records
    let item = sample_clip_item();
    let mut iout: Option<ClipItem> = None;
    let io = &mut iout as *mut Option<ClipItem> as Ctx;
    let mut inbuf: Vec<u8> = Vec::with_capacity(4096);
    let mut outbuf = vec![0u8; 4096];
    record(&mut out, "record.in-mixed@apple/repr-c-views", 1, 500, |_| unsafe {
        let mut tags = [FlStr { ptr: std::ptr::null(), len: 0 }; 8];
        let v = clip_view(&item, &mut tags);
        fl_rec_view_in(&v);
    });
    record(&mut out, "record.round-trip@apple/repr-c-views", 1, 500, |_| unsafe {
        let mut tags = [FlStr { ptr: std::ptr::null(), len: 0 }; 8];
        let v = clip_view(&item, &mut tags);
        fl_rec_view_rt(&v, io, take_item);
        black_box(iout.take());
    });
    record(&mut out, "record.round-trip@apple/flat-buffer", 1, 500, |_| {
        black_box(flat_clip_rt(&item, &mut inbuf, &mut outbuf));
    });
    let s = FlSample { id: 7, ok: true, x: 1.5, y: 2.5 };
    let mut sbuf: Vec<u8> = Vec::with_capacity(64);
    let mut sout_b = [0u8; 64];
    record(&mut out, "record.scalar@apple/by-pointer", 1, 500, |_| unsafe {
        let mut o = FlSample::default();
        fl_sample_ptr(&s, &mut o);
        black_box(o);
    });
    record(&mut out, "record.scalar@apple/by-value-memory", 1, 500, |_| unsafe { black_box(fl_sample_val(s)); });
    record(&mut out, "record.scalar-hfa@apple/by-value-registers", 1, 500, |_| unsafe {
        black_box(fl_point_val(FlPoint { x: 1.0, y: 2.0 }));
    });
    record(&mut out, "record.scalar@apple/flat-buffer", 1, 500, |_| unsafe {
        sbuf.clear();
        put_sample(&mut sbuf, &s);
        fl_sample_flat(sbuf.as_ptr(), sout_b.as_mut_ptr());
        black_box(get_sample(&mut Rd(&sout_b)));
    });
    let list: Vec<FlSample> = (0..100).map(|i| FlSample { id: i, ok: i % 2 == 0, x: i as f64, y: 1.0 }).collect();
    let mut lout: Option<Vec<FlSample>> = None;
    let lo = &mut lout as *mut Option<Vec<FlSample>> as Ctx;
    let mut lbuf: Vec<u8> = Vec::with_capacity(4096);
    let mut lobuf = vec![0u8; 4096];
    record(&mut out, "record.list-100@apple/swift-array-memcpy", 1, 200, |_| unsafe {
        fl_list_array(list.as_ptr(), 100, lo, take_samples);
        black_box(lout.take());
    });
    record(&mut out, "record.list-100@apple/in-place-vec", 1, 200, |_| unsafe {
        let mut v: Vec<FlSample> = Vec::with_capacity(100);
        fl_list_inplace(list.as_ptr(), 100, v.as_mut_ptr());
        v.set_len(100);
        black_box(v);
    });
    record(&mut out, "record.list-100@apple/flat-buffer", 1, 200, |_| unsafe {
        lbuf.clear();
        for x in &list { put_sample(&mut lbuf, x); }
        fl_list_flat(lbuf.as_ptr(), 100, lobuf.as_mut_ptr());
        let mut r = Rd(&lobuf);
        let v: Vec<FlSample> = (0..100).map(|_| get_sample(&mut r)).collect();
        black_box(v);
    });

    // Group 6a
    audit_pingpong(&mut out, "async.wake@apple/spin", Arc::new(Spin(AtomicU32::new(0))), Arc::new(Spin(AtomicU32::new(0))));
    audit_pingpong(&mut out, "async.wake@apple/ulock", Arc::new(Ulock(AtomicU32::new(0), false)), Arc::new(Ulock(AtomicU32::new(0), false)));
    audit_pingpong(&mut out, "async.wake@apple/os-sync-wait", Arc::new(Ulock(AtomicU32::new(0), true)), Arc::new(Ulock(AtomicU32::new(0), true)));
    audit_pingpong(&mut out, "async.wake@apple/thread-park", Arc::new(Park(AtomicBool::new(false), OnceLock::new())), Arc::new(Park(AtomicBool::new(false), OnceLock::new())));
    audit_pingpong(&mut out, "async.wake@apple/mutex-condvar", Arc::new(Cv(Mutex::new(false), Condvar::new())), Arc::new(Cv(Mutex::new(false), Condvar::new())));
    audit_pingpong(&mut out, "async.wake@apple/dispatch-semaphore", Arc::new(Sem(unsafe { dispatch_semaphore_create(0) } as usize)), Arc::new(Sem(unsafe { dispatch_semaphore_create(0) } as usize)));

    // Group 6b (Divan runs 10_000 inner ops per iter)
    record(&mut out, "async.spawn-10k@apple/task", 10_000, 1, |_| unsafe { fl_spawn_many(10_000, false) });
    record(&mut out, "async.spawn-10k@apple/task-detached", 10_000, 1, |_| unsafe { fl_spawn_many(10_000, true) });
    record(&mut out, "async.spawn-10k@apple/task-immediate", 10_000, 1, |_| unsafe { fl_immediate_many(10_000) });
    record(&mut out, "async.spawn-10k@apple/task-immediate-nocapture", 10_000, 1, |_| unsafe { fl_immediate_many_nocapture(10_000) });
    record(&mut out, "async.continuation-sync@apple/unsafe", 10_000, 1, |_| unsafe { fl_continuation_loop(10_000, false) });
    record(&mut out, "async.continuation-sync@apple/checked", 10_000, 1, |_| unsafe { fl_continuation_loop(10_000, true) });
    record(&mut out, "async.await-no-suspend@apple/inline", 10_000, 1, |_| unsafe { black_box(fl_await_loop(10_000)); });
    record(&mut out, "async.resume-foreign@apple/unsafe-continuation", 10_000, 1, |_| unsafe { fl_resume_pingpong(10_000) });

    // Group 6c
    let w = Waiter::new();
    for (op, mech, start) in [
        ("no-suspend", "task-immediate", fl_task_immediate as Start),
        ("suspend", "task", fl_task as Start),
        ("suspend", "task-detached", fl_task_detached as Start),
        ("suspend", "task-immediate-yield", fl_task_immediate_yield as Start),
        ("suspend", "dispatch-global-swift", fl_dispatch_global as Start),
        ("suspend", "dispatch-async-f-rust", rust_dispatch_global as Start),
    ] {
        record(&mut out, format!("async.{op}@apple/{mech}-spin"), 1, 200, |_| unsafe {
            start(w.ctx(), done_spin);
            black_box(w.wait_spin());
        });
        record(&mut out, format!("async.{op}@apple/{mech}-ulock"), 1, 200, |_| unsafe {
            start(w.ctx(), done_ulock);
            black_box(w.wait_ulock());
        });
        record(&mut out, format!("async.{op}@apple/{mech}-park"), 1, 200, |_| unsafe {
            start(w.ctx(), done_park);
            black_box(w.wait_park());
        });
    }

    // Group 7 (1000 ops per iter except rust ref = 1)
    let cb = unsafe { fl_closure_wrap(std::ptr::null_mut(), step) };
    let fstep: unsafe extern "C" fn(Ctx, isize) -> isize = black_box(step);
    record(&mut out, "closure.int-to-int@apple/c-fn-ptr", 1000, 10, |i| unsafe {
        black_box(fl_closure_loop(1000, i as isize, std::ptr::null_mut(), step));
    });
    record(&mut out, "closure.int-to-int@apple/swift-closure-wrapper", 1000, 10, |i| unsafe {
        black_box(fl_closure_wrapped_loop(cb, 1000, i as isize, false));
    });
    record(&mut out, "closure.int-to-int@apple/swift-throwing-wrapper", 1000, 10, |i| unsafe {
        black_box(fl_closure_wrapped_loop(cb, 1000, i as isize, true));
    });
    record(&mut out, "closure.int-to-int@apple/rust-fn-ptr-ref", 1, 1000, |i| unsafe {
        black_box(fstep(std::ptr::null_mut(), i as isize));
    });

    // Group 8 (1000 ops per iter)
    let hub = unsafe { fl_hub(std::ptr::null_mut(), on_tap, on_tap_s, on_tap_bytes) };
    record(&mut out, "event.scalar@apple/plain-property", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 0) });
    record(&mut out, "event.scalar@apple/atomic-ptr", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 1) });
    record(&mut out, "event.scalar@apple/mutex-list", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 2) });
    EVENT_OWNED.store(false, Ordering::Relaxed);
    record(&mut out, "event.string@apple/view-borrow", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 3) });
    EVENT_OWNED.store(true, Ordering::Relaxed);
    record(&mut out, "event.string@apple/view-owned", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 3) });
    record(&mut out, "event.string@apple/flat-buffer", 1000, 10, |_| unsafe { fl_emit(hub, 1000, 4) });

    // Group 9
    let tok = unsafe { fl_ref_token(m) };
    let weak = unsafe { fl_ref_weakly_held() };
    record(&mut out, "object.pass-and-drop@apple/swift-release-thunk", 1, 500, |_| unsafe {
        let p = fl_ref_token(m);
        fl_ref_release(p);
    });
    record(&mut out, "object.clone-drop@apple/swift-thunks", 1, 500, |_| unsafe { fl_ref_retain(tok); fl_ref_release(tok); });
    record(&mut out, "object.clone-drop@apple/swift-retain-release", 1, 500, |_| unsafe { swift_retain(tok); swift_release(tok); });
    record(&mut out, "object.clone-drop@apple/objc-retain-release", 1, 500, |_| unsafe { objc_retain(tok); objc_release(tok); });
    record(&mut out, "object.clone-drop-weak@apple/swift-retain-release", 1, 500, |_| unsafe { swift_retain(weak); swift_release(weak); });
    record(&mut out, "object.clone-drop-weak@apple/objc-retain-release", 1, 500, |_| unsafe { objc_retain(weak); objc_release(weak); });
    record(&mut out, "object.lend-call@apple/guaranteed-ref", 1, 500, |_| unsafe { black_box(fl_ref_use_guaranteed(tok)); });
    record(&mut out, "object.lend-call@apple/take-unretained", 1, 500, |_| unsafe { black_box(fl_ref_use_unretained(tok)); });
    record(&mut out, "object.pass-and-take@apple/take-retained", 1, 500, |_| unsafe {
        let q = fl_ref_token(m);
        fl_ref_take(q);
    });
    record(&mut out, "object.alloc-drop@apple/new-token", 1, 500, |_| unsafe {
        let q = fl_ref_new();
        fl_ref_release(q);
    });
    for t in [1usize, 2, 4, 8] {
        out.push(Entry {
            id: format!("object.clone-drop-contended-{t}t@apple/swift-retain-release"),
            ops_per_iter: 1,
            allocs_per_op: 0.0,
            alloc_bytes_per_op: 0.0,
        });
    }

    // Group 10
    const MB: usize = 1 << 20;
    let block = unsafe { calloc(1, 4096) } as *mut u8;
    record(&mut out, "buffer.field-rust@apple/volatile", 1, 1000, |i| unsafe {
        std::ptr::write_volatile(block.add(64) as *mut f32, i as f32);
        black_box(std::ptr::read_volatile(block.add(128) as *const f32));
    });
    record(&mut out, "buffer.field-platform@apple/raw-ptr", 1000, 10, |_| unsafe { black_box(fl_buf_loop(block, 1000)); });
    unsafe { free(block as Ctx) };
    record(&mut out, "buffer.shared-block-1m@apple/malloc", 1, 100, |_| unsafe { free(black_box(malloc(MB))) });
    record(&mut out, "buffer.shared-block-1m@apple/malloc-touch", 1, 100, |_| unsafe {
        let p = malloc(MB) as *mut u64;
        std::ptr::write_volatile(p, 1);
        free(black_box(p as Ctx));
    });
    record(&mut out, "buffer.shared-block-1m@apple/calloc", 1, 100, |_| unsafe { free(black_box(calloc(1, MB))) });
    record(&mut out, "buffer.shared-block-1m@apple/posix-memalign-16k", 1, 100, |_| unsafe {
        let mut p = std::ptr::null_mut();
        posix_memalign(&mut p, 16384, MB);
        free(black_box(p));
    });
    record(&mut out, "buffer.shared-block-1m@apple/mmap", 1, 100, |_| unsafe {
        let p = mmap(std::ptr::null_mut(), MB, 3, 0x1002, -1, 0);
        munmap(black_box(p), MB);
    });
    record(&mut out, "buffer.shared-block-1m@apple/mmap-touch", 1, 100, |_| unsafe {
        let p = mmap(std::ptr::null_mut(), MB, 3, 0x1002, -1, 0);
        std::ptr::write_volatile(p as *mut u64, 1);
        munmap(black_box(p), MB);
    });
    record(&mut out, "buffer.shared-block-1m@apple/vm-allocate", 1, 100, |_| unsafe {
        let mut a = 0usize;
        vm_allocate(mach_task_self_, &mut a, MB, 1);
        vm_deallocate(mach_task_self_, black_box(a), MB);
    });
    record(&mut out, "buffer.shared-block-1m@apple/swift-raw-alloc", 1, 100, |_| unsafe { fl_buf_alloc_swift(MB as isize, false) });
    record(&mut out, "buffer.shared-block-1m@apple/swift-raw-alloc-touch", 1, 100, |_| unsafe { fl_buf_alloc_swift(MB as isize, true) });
    record(&mut out, "buffer.shared-block-1m@apple/swift-data-zeroed", 1, 100, |_| unsafe { fl_buf_data(MB as isize) });

    // Group 11: Main actor (we are running on a background thread while main runs CFRunLoopRun)
    let wm = Waiter::new();
    for (mech, start) in [
        ("dispatch-main-async", fl_main_async as Start),
        ("dispatch-async-f-rust", rust_dispatch_main as Start),
        ("task-main-actor", fl_main_task as Start),
        ("task-immediate-main-actor", fl_main_task_immediate as Start),
        ("task-main-actor-run", fl_main_run_from_task as Start),
        ("cf-runloop-perform", fl_main_cfperform as Start),
    ] {
        record(&mut out, format!("main-actor.bg-to-main@apple/{mech}-spin"), 1, 100, |_| unsafe {
            start(wm.ctx(), done_spin);
            black_box(wm.wait_spin());
        });
        record(&mut out, format!("main-actor.bg-to-main@apple/{mech}-ulock"), 1, 100, |_| unsafe {
            start(wm.ctx(), done_ulock);
            black_box(wm.wait_ulock());
        });
    }
    record(&mut out, "main-actor.bg-to-main@apple/dispatch-main-sync-swift", 1, 100, |_| unsafe {
        black_box(fl_main_sync());
    });
    record(&mut out, "main-actor.bg-to-main@apple/dispatch-sync-f-rust", 1, 100, |_| unsafe {
        let mut v = 0isize;
        dispatch_sync_f(main_queue(), &mut v as *mut isize as Ctx, main_sync_rust);
        black_box(v);
    });
    on_main(|| {
        record(&mut out, "main-actor.on-main@apple/direct-call-ref", 1, 500, |i| unsafe { black_box(fl_add(i as i32, 40)); });
        record(&mut out, "main-actor.on-main@apple/pthread-main-np", 1, 500, |_| unsafe { black_box(pthread_main_np()); });
        record(&mut out, "main-actor.on-main@apple/thread-is-main-thread", 1, 500, |i| unsafe { black_box(fl_on_main_is_main_thread(i as isize)); });
        record(&mut out, "main-actor.on-main@apple/assume-isolated", 1, 500, |i| unsafe { black_box(fl_on_main_assume(i as isize)); });
        let w2 = Waiter::new();
        record(&mut out, "main-actor.on-main@apple/task-immediate-inline", 1, 200, |_| unsafe {
            fl_main_task_immediate(w2.ctx(), done_spin);
            black_box(w2.wait_spin());
        });
    });

    // Group 12
    let mut code = 0i32;
    record(&mut out, "service.lookup@apple/direct-noinline-ref", 1, 500, |i| { black_box(ServiceImpl.call(i as i32)); });
    record(&mut out, "service.lookup@apple/oncelock-dyn", 1, 500, |i| { black_box(SERVICE.get().unwrap().call(i as i32)); });
    record(&mut out, "load.module-lookup@apple/atomic-ptr-acquire", 1, 500, |i| unsafe {
        let t = CACHED_TABLE.load(Ordering::Acquire);
        black_box(((*t).add)(i as i32, 40));
    });
    record(&mut out, "load.module-lookup@apple/atomic-ptr-relaxed", 1, 500, |i| unsafe {
        let t = CACHED_TABLE.load(Ordering::Relaxed);
        black_box(((*t).add)(i as i32, 40));
    });
    record(&mut out, "error.rust-result@apple/ok-code", 1, 500, |i| { black_box(result_code(false, i as i32)).ok(); });
    record(&mut out, "error.rust-result@apple/err-code", 1, 500, |i| { black_box(result_code(true, i as i32)).ok(); });
    record(&mut out, "error.rust-result@apple/err-string", 1, 500, |i| { let _ = black_box(result_string(true, i as i32)); });
    record(&mut out, "error.throw@apple/code-ok", 1, 500, |i| unsafe { black_box(fl_err_code(false, i as i32, &mut code)); });
    record(&mut out, "error.throw@apple/code-err", 1, 500, |i| unsafe { black_box(fl_err_code(true, i as i32, &mut code)); });
    record(&mut out, "error.throw@apple/typed-throws-ok", 1, 500, |i| unsafe { black_box(fl_err_typed(false, i as i32, &mut code)); });
    record(&mut out, "error.throw@apple/typed-throws-err", 1, 500, |i| unsafe { black_box(fl_err_typed(true, i as i32, &mut code)); });
    record(&mut out, "error.throw@apple/untyped-throws-ok", 1, 500, |i| unsafe { black_box(fl_err_untyped(false, i as i32, &mut code)); });
    record(&mut out, "error.throw@apple/untyped-throws-err", 1, 500, |i| unsafe { black_box(fl_err_untyped(true, i as i32, &mut code)); });

    out
}

fn main() {
    std::thread::spawn(|| {
        let entries = audit_all();
        println!("{{");
        for (idx, e) in entries.iter().enumerate() {
            let comma = if idx + 1 == entries.len() { "" } else { "," };
            println!(
                "  \"{}\": {{\"ops_per_iter\": {}, \"allocs_per_op\": {:.4}, \"alloc_bytes_per_op\": {:.2}}}{}",
                e.id, e.ops_per_iter, e.allocs_per_op, e.alloc_bytes_per_op, comma
            );
        }
        println!("}}");
        std::process::exit(0);
    });
    unsafe { fl_run_main_loop() };
}
