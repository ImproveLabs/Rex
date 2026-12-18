//! Nanoseconds per Rust→Swift call through the generated API, in a release build of both sides.
//! Run with `cargo bench -p rexc-apple-fixture`. Each case runs `ITERATIONS` calls per sample on one
//! thread and reports the median and the minimum of `SAMPLES` samples.
use rexc::Closure;
use rexc_apple_fixture::{Callbacks, ClipItem, Clipboard};
use std::hint::black_box;
use std::time::Instant;

const SAMPLES: usize = 15;
const ITERATIONS: usize = 200_000;

fn bench(name: &str, mut body: impl FnMut()) {
    for _ in 0..ITERATIONS / 10 {
        body();
    }
    let mut samples: Vec<f64> = (0..SAMPLES)
        .map(|_| {
            let start = Instant::now();
            for _ in 0..ITERATIONS {
                body();
            }
            start.elapsed().as_nanos() as f64 / ITERATIONS as f64
        })
        .collect();
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!("{name:<44} median {:>7.1} ns/call   min {:>7.1} ns/call", samples[SAMPLES / 2], samples[0]);
}

fn main() {
    let clipboard = Clipboard::get();
    let item =
        ClipItem { text: "hello world".into(), tags: vec!["a".into(), "bb".into()], pinned: true, score: Some(1.5) };
    let text = "hello world";

    bench("baseline: Rust function, no call into Swift", || {
        black_box(black_box(2i64).wrapping_add(black_box(40)));
    });
    bench("primitive: add(a: Int, b: Int) -> Int [direct]", || {
        black_box(clipboard.add(black_box(2), black_box(40)).unwrap());
    });
    bench("no arguments: noop() [buffer]", || {
        clipboard.noop().unwrap();
    });
    bench("string: echo(String) -> String [buffer]", || {
        black_box(clipboard.echo(black_box(text)).unwrap());
    });
    bench("record: roundTrip(ClipItem) -> ClipItem [buffer]", || {
        black_box(clipboard.round_trip(black_box(&item)).unwrap());
    });
    bench("property: ready -> Bool [direct]", || {
        black_box(clipboard.ready().unwrap());
    });
    bench("async: clear() [async]", || {
        rexc::block_on(clipboard.clear()).unwrap();
    });

    // Swift calling a Rust closure: one member call runs the closure CLOSURE_CALLS times, so the member call and the
    // closure's setup (encoding it, Swift wrapping it) spread across the calls.
    const CLOSURE_CALLS: i64 = 1_000;
    let callbacks = Callbacks::get();
    let step = Closure::try_new(|value: i64| Ok(value.wrapping_add(1)));
    let mut samples: Vec<f64> = (0..SAMPLES)
        .map(|_| {
            let rounds = ITERATIONS / CLOSURE_CALLS as usize;
            let start = Instant::now();
            for _ in 0..rounds {
                black_box(callbacks.iterate(CLOSURE_CALLS, black_box(0), &step).unwrap());
            }
            start.elapsed().as_nanos() as f64 / (rounds as f64 * CLOSURE_CALLS as f64)
        })
        .collect();
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "{:<44} median {:>7.1} ns/call   min {:>7.1} ns/call",
        "closure: Swift calls (Int) throws -> Int",
        samples[SAMPLES / 2],
        samples[0]
    );
    callbacks.install_stepper(Closure::try_new(|value: i64| Ok(value.wrapping_add(1)))).unwrap();
    for (label, call) in [
        (
            "installed: cached (Int) throws -> Int",
            (|c: &Callbacks| c.iterate_installed(CLOSURE_CALLS, black_box(0)).unwrap()) as fn(&Callbacks) -> i64,
        ),
        (
            "installed: per-call lookup (Int) -> Int",
            (|c: &Callbacks| c.iterate_installed_lookup(CLOSURE_CALLS, black_box(0)).unwrap()) as fn(&Callbacks) -> i64,
        ),
    ] {
        let mut samples: Vec<f64> = (0..SAMPLES)
            .map(|_| {
                let rounds = ITERATIONS / CLOSURE_CALLS as usize;
                let start = Instant::now();
                for _ in 0..rounds {
                    black_box(call(&callbacks));
                }
                start.elapsed().as_nanos() as f64 / (rounds as f64 * CLOSURE_CALLS as f64)
            })
            .collect();
        samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
        println!("{:<44} median {:>7.1} ns/call   min {:>7.1} ns/call", label, samples[SAMPLES / 2], samples[0]);
    }
    let string = Closure::try_new(|text: String| Ok(text));
    let items: Vec<String> = (0..CLOSURE_CALLS).map(|_| text.to_string()).collect();
    let mut samples: Vec<f64> = (0..SAMPLES)
        .map(|_| {
            let rounds = ITERATIONS / CLOSURE_CALLS as usize;
            let start = Instant::now();
            for _ in 0..rounds {
                black_box(callbacks.map(&items, &string).unwrap());
            }
            start.elapsed().as_nanos() as f64 / (rounds as f64 * CLOSURE_CALLS as f64)
        })
        .collect();
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!(
        "{:<44} median {:>7.1} ns/item   min {:>7.1} ns/item",
        "closure: map([String]) with (String) -> String",
        samples[SAMPLES / 2],
        samples[0]
    );
}
