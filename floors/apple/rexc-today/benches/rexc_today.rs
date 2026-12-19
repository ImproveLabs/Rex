//! Rexc-today benchmarks on Apple, ported to Divan.
use divan::{black_box, Bencher};
use rexc_apple_fixture::{ClipItem, Clipboard, Handles, Point, RexcBuffers, Shape, Shapes};
use rexc_today::strings;
use std::sync::atomic::{AtomicUsize, Ordering};

#[global_allocator]
static ALLOC: divan::AllocProfiler = divan::AllocProfiler::system();

fn main() {
    divan::main();
}

#[divan::bench(name = "call.sync-add@apple/rexc-today")]
fn rt_add(bencher: Bencher) {
    let clipboard = Clipboard::get();
    bencher.bench_local(|| black_box(clipboard.add(black_box(2), black_box(40)).unwrap()));
}

#[divan::bench(name = "property.get-bool@apple/rexc-today")]
fn rt_ready(bencher: Bencher) {
    let clipboard = Clipboard::get();
    bencher.bench_local(|| black_box(clipboard.ready().unwrap()));
}

#[divan::bench(name = "string.echo-ascii-16@apple/rexc-today")]
fn rt_echo_ascii16(bencher: Bencher) {
    let clipboard = Clipboard::get();
    let s = strings().remove(0).1;
    bencher.bench_local(|| black_box(clipboard.echo(black_box(&s)).unwrap()));
}

#[divan::bench(name = "string.echo-nonascii-16@apple/rexc-today")]
fn rt_echo_nonascii16(bencher: Bencher) {
    let clipboard = Clipboard::get();
    let s = strings().remove(1).1;
    bencher.bench_local(|| black_box(clipboard.echo(black_box(&s)).unwrap()));
}

#[divan::bench(name = "string.echo-ascii-1k@apple/rexc-today")]
fn rt_echo_ascii1k(bencher: Bencher) {
    let clipboard = Clipboard::get();
    let s = strings().remove(2).1;
    bencher.bench_local(|| black_box(clipboard.echo(black_box(&s)).unwrap()));
}

#[divan::bench(name = "string.echo-nonascii-1k@apple/rexc-today")]
fn rt_echo_nonascii1k(bencher: Bencher) {
    let clipboard = Clipboard::get();
    let s = strings().remove(3).1;
    bencher.bench_local(|| black_box(clipboard.echo(black_box(&s)).unwrap()));
}

#[divan::bench(name = "record.round-trip@apple/rexc-today")]
fn rt_round_trip(bencher: Bencher) {
    let clipboard = Clipboard::get();
    let item = ClipItem { text: "hello world".into(), tags: vec!["a".into(), "bb".into()], pinned: true, score: Some(1.5) };
    bencher.bench_local(|| black_box(clipboard.round_trip(black_box(&item)).unwrap()));
}

#[divan::bench(name = "bytes.echo-16@apple/rexc-today")]
fn rt_bytes_16(bencher: Bencher) {
    let buffers = RexcBuffers::get();
    let v: Vec<u8> = (0..16).map(|i| i as u8).collect();
    bencher.bench_local(|| black_box(buffers.echo_bytes(black_box(&v)).unwrap()));
}

#[divan::bench(name = "bytes.echo-1k@apple/rexc-today")]
fn rt_bytes_1k(bencher: Bencher) {
    let buffers = RexcBuffers::get();
    let v: Vec<u8> = (0..1024).map(|i| i as u8).collect();
    bencher.bench_local(|| black_box(buffers.echo_bytes(black_box(&v)).unwrap()));
}

#[divan::bench(name = "bytes.echo-64k@apple/rexc-today")]
fn rt_bytes_64k(bencher: Bencher) {
    let buffers = RexcBuffers::get();
    let v: Vec<u8> = (0..65536).map(|i| i as u8).collect();
    bencher.bench_local(|| black_box(buffers.echo_bytes(black_box(&v)).unwrap()));
}

#[divan::bench(name = "record.list-100@apple/rexc-today")]
fn rt_polygon_100(bencher: Bencher) {
    let shapes = Shapes::get();
    let polygon = Shape::Polygon((0..100).map(|i| Point { x: i as f64, y: 1.0 }).collect());
    bencher.bench_local(|| black_box(shapes.round_trip(black_box(&polygon)).unwrap()));
}

#[divan::bench(name = "event.scalar-no-sub@apple/rexc-today")]
fn rt_announce_no_sub(bencher: Bencher) {
    let shapes = Shapes::get();
    let dot = Shape::Dot(Point { x: 1.0, y: 2.0 });
    bencher.bench_local(|| shapes.announce(black_box(&dot)).unwrap());
}

#[divan::bench(name = "event.scalar@apple/rexc-today")]
fn rt_announce_one_sub(bencher: Bencher) {
    let shapes = Shapes::get();
    let dot = Shape::Dot(Point { x: 1.0, y: 2.0 });
    let received = std::sync::Arc::new(AtomicUsize::new(0));
    let r = received.clone();
    let subscription = shapes
        .on_drawn(move |shape| {
            black_box(shape.unwrap());
            r.fetch_add(1, Ordering::Relaxed);
        })
        .unwrap();
    bencher.bench_local(|| shapes.announce(black_box(&dot)).unwrap());
    assert!(received.load(Ordering::Relaxed) > 0);
    drop(subscription);
}

#[divan::bench(name = "object.clone-drop@apple/rexc-today")]
fn rt_shared_ref_clone(bencher: Bencher) {
    let handles = Handles::get();
    let token = handles.make_token("t").unwrap();
    bencher.bench_local(|| black_box(black_box(&token).clone()));
}

#[divan::bench(name = "object.lend-call@apple/rexc-today")]
fn rt_token_name(bencher: Bencher) {
    let handles = Handles::get();
    let token = handles.make_token("t").unwrap();
    bencher.bench_local(|| black_box(handles.token_name(Some(black_box(&token))).unwrap()));
}

#[divan::bench(name = "error.throw@apple/rexc-today-ok")]
fn rt_must_read_ok(bencher: Bencher) {
    let clipboard = Clipboard::get();
    clipboard.write("x").unwrap();
    bencher.bench_local(|| black_box(clipboard.must_read().unwrap()));
}

#[divan::bench(name = "async.no-suspend@apple/rexc-today")]
fn rt_clear_async(bencher: Bencher) {
    let clipboard = Clipboard::get();
    bencher.bench_local(|| rexc::block_on(clipboard.clear()).unwrap());
}

#[divan::bench(name = "error.throw@apple/rexc-today-err")]
fn rt_must_read_err(bencher: Bencher) {
    let clipboard = Clipboard::get();
    rexc::block_on(clipboard.clear()).unwrap();
    bencher.bench_local(|| black_box(clipboard.must_read().unwrap_err()));
}
