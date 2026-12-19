//! Untimed libmalloc allocation audit for `rexc-today`.
use rexc_apple_fixture::{ClipItem, Clipboard, Handles, MainThread, Point, RexcBuffers, Shape, Shapes};
use rexc_today::{measure_allocs, strings, CFRunLoopRun};
use std::hint::black_box;
use std::sync::atomic::{AtomicUsize, Ordering};

fn main() {
    std::thread::spawn(|| {
        let mut out: Vec<(String, f64, f64)> = Vec::new();
        let mut rec = |id: &str, iters: usize, f: &mut dyn FnMut()| {
            let (a, b) = measure_allocs(iters, f);
            out.push((id.to_string(), a, b));
        };
        let clipboard = Clipboard::get();
        rec("call.sync-add@apple/rexc-today", 500, &mut || { black_box(clipboard.add(2, 40).unwrap()); });
        rec("property.get-bool@apple/rexc-today", 500, &mut || { black_box(clipboard.ready().unwrap()); });
        for (k, s) in strings() {
            rec(&format!("string.echo-{k}@apple/rexc-today"), 200, &mut || { black_box(clipboard.echo(&s).unwrap()); });
        }
        let item = ClipItem { text: "hello world".into(), tags: vec!["a".into(), "bb".into()], pinned: true, score: Some(1.5) };
        rec("record.round-trip@apple/rexc-today", 200, &mut || { black_box(clipboard.round_trip(&item).unwrap()); });
        let buffers = RexcBuffers::get();
        for (size, k) in [(16usize, "16"), (1024, "1k"), (65536, "64k")] {
            let v: Vec<u8> = (0..size).map(|i| i as u8).collect();
            rec(&format!("bytes.echo-{k}@apple/rexc-today"), 200, &mut || { black_box(buffers.echo_bytes(&v).unwrap()); });
        }
        let shapes = Shapes::get();
        let polygon = Shape::Polygon((0..100).map(|i| Point { x: i as f64, y: 1.0 }).collect());
        rec("record.list-100@apple/rexc-today", 200, &mut || { black_box(shapes.round_trip(&polygon).unwrap()); });
        let dot = Shape::Dot(Point { x: 1.0, y: 2.0 });
        rec("event.scalar-no-sub@apple/rexc-today", 200, &mut || { shapes.announce(&dot).unwrap(); });
        let r = std::sync::Arc::new(AtomicUsize::new(0));
        let r2 = r.clone();
        let sub = shapes.on_drawn(move |s| { black_box(s.unwrap()); r2.fetch_add(1, Ordering::Relaxed); }).unwrap();
        rec("event.scalar@apple/rexc-today", 200, &mut || { shapes.announce(&dot).unwrap(); });
        drop(sub);
        let handles = Handles::get();
        let token = handles.make_token("t").unwrap();
        rec("object.clone-drop@apple/rexc-today", 500, &mut || { black_box(token.clone()); });
        rec("object.lend-call@apple/rexc-today", 200, &mut || { black_box(handles.token_name(Some(&token)).unwrap()); });
        clipboard.write("x").unwrap();
        rec("error.throw@apple/rexc-today-ok", 200, &mut || { black_box(clipboard.must_read().unwrap()); });
        rec("async.no-suspend@apple/rexc-today", 200, &mut || { rexc::block_on(clipboard.clear()).unwrap(); });
        rexc::block_on(clipboard.clear()).unwrap();
        rec("error.throw@apple/rexc-today-err", 200, &mut || { black_box(clipboard.must_read().unwrap_err()); });
        let main = MainThread::get();
        rec("main-actor.bg-to-main@apple/rexc-today", 100, &mut || { black_box(rexc::block_on(main.is_main_thread()).unwrap()); });

        println!("{{");
        for (i, (id, a, b)) in out.iter().enumerate() {
            let comma = if i + 1 == out.len() { "" } else { "," };
            println!("  \"{id}\": {{\"ops_per_iter\": 1, \"allocs_per_op\": {a:.4}, \"alloc_bytes_per_op\": {b:.2}}}{comma}");
        }
        println!("}}");
        std::process::exit(0);
    });
    unsafe { CFRunLoopRun() };
}
