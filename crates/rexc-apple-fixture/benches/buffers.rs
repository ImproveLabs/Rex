//! Rexc buffers on Apple platforms, release build of both sides: per-field access (Rust view against a bare
//! pointer; Swift view, snapshot and array), the hand-over, Rust-driven and Swift-driven frames beside the
//! copying `Data` path, and call-scoped buffers at 1 MB and 16 MB. Run with
//! `cargo bench -p rexc-apple-fixture --bench buffers`. Each line: median and min of SAMPLES samples.
use std::ffi::c_void;
use std::hint::black_box;
use std::time::Instant;

use rexc::rexc_buffer::{Bound, RegionExt};
use rexc::RexcBuffer;
use rexc_apple_fixture::buffer_layouts::{compute, Frame};
use rexc_apple_fixture::RexcBuffers;

const SAMPLES: usize = 9;

fn report(name: &str, mut samples: Vec<f64>) {
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!("{name:<52} median {:>10.2} ns   min {:>10.2} ns", samples[samples.len() / 2], samples[0]);
}

fn bench(name: &str, iterations: usize, mut body: impl FnMut(usize)) {
    for i in 0..iterations / 10 {
        body(i);
    }
    let samples = (0..SAMPLES)
        .map(|_| {
            let start = Instant::now();
            for i in 0..iterations {
                body(i);
            }
            start.elapsed().as_nanos() as f64 / iterations as f64
        })
        .collect();
    report(name, samples);
}

extern "C" fn step(context: *mut c_void) {
    let frame = unsafe { &*(context as *const Bound<RexcBuffer, Frame>) };
    compute(&frame.view());
}

fn main() {
    let module = RexcBuffers::get();
    let buffer = RexcBuffer::allocate(Frame::SIZE).unwrap();
    let view = buffer.view::<Frame>().unwrap();
    let limit = view.wrist().limit();
    let raw = limit.as_ptr() as *mut f32;

    bench("rust view field set+get (wrist.limit)", 10_000_000, |i| {
        limit.set(i as f32);
        black_box(limit.get());
    });
    bench("floor: rust bare pointer set+get (volatile)", 10_000_000, |i| unsafe {
        std::ptr::write_volatile(raw, i as f32);
        black_box(std::ptr::read_volatile(raw));
    });
    bench("rust compute only (Rust's half of a frame)", 1_000_000, |_| compute(black_box(&view)));

    // Swift's side, timed in Swift: one sample per call.
    let mut swift: std::collections::BTreeMap<String, Vec<f64>> = Default::default();
    for _ in 0..SAMPLES {
        for line in module.bench_swift(1_000_000).unwrap().lines() {
            if let Some((key, value)) = line.split_once('=') {
                if key != "sink" {
                    swift.entry(key.to_string()).or_default().push(value.parse().unwrap());
                }
            }
        }
    }
    for (key, samples) in swift {
        report(&format!("swift {key}"), samples);
    }

    // The hand-over, both ways, beside a call with one Int.
    bench("handover swift->rust: frame() -> RexcBuffer", 1_000_000, |_| drop(module.frame().unwrap()));
    bench("handover rust->swift: take(RexcBuffer)", 1_000_000, |_| module.take(&buffer).unwrap());
    bench("floor: nop(Int32) [direct]", 1_000_000, |i| module.nop(i as i32).unwrap());

    // Frames.
    let frame = Box::new(Bound::<RexcBuffer, Frame>::new(module.frame().unwrap()).unwrap());
    let shared = frame.view();
    let mut tick = 1;
    bench("rust-driven frame: exchange(tick) + compute", 1_000_000, |_| {
        module.exchange(tick).unwrap();
        compute(&shared);
        tick += 1;
    });
    let mut commands = vec![0u8; Frame::SIZE];
    bench("copying frame: exchangeBytes(Data) -> Data", 200_000, |i| {
        let input = module.exchange_bytes(&commands, i as i32).unwrap();
        commands[..64].copy_from_slice(&input[..64]);
    });
    let context = &*frame as *const _ as u64;
    let step = step as extern "C" fn(*mut c_void) as usize as u64;
    let mut from = 1_000_000;
    for (name, snapshot) in
        [("swift-driven frame: views + C call", false), ("swift-driven frame: snapshot (unchecked) + C call", true)]
    {
        module.swift_driven(100_000, from, step, context, snapshot).unwrap();
        from += 100_000;
        let samples = (0..SAMPLES)
            .map(|_| {
                let start = Instant::now();
                assert_eq!(module.swift_driven(100_000, from, step, context, snapshot).unwrap(), 0);
                from += 100_000;
                start.elapsed().as_nanos() as f64 / 100_000.0
            })
            .collect();
        report(name, samples);
    }

    // Call-scoped.
    for len in [1usize << 20, 16 << 20] {
        let big = RexcBuffer::allocate(len).unwrap();
        bench(&format!("call-scoped {} MB: echo(RexcBuffer)", len >> 20), 100_000, |_| drop(module.echo(&big).unwrap()));
        let data = vec![1; len];
        bench(&format!("call-scoped {} MB: echoBytes(Data) (copying)", len >> 20), 20, |_| {
            drop(module.echo_bytes(&data))
        });
    }
}
