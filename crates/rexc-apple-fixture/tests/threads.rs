//! Calls from many Rust threads at once, with events delivered on each sending thread.
use rexc_apple_fixture::{ClipItem, Clipboard};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

#[test]
fn many_threads() {
    let clipboard = Clipboard::get();
    let delivered = Arc::new(AtomicUsize::new(0));
    let counter = delivered.clone();
    let subscription = clipboard
        .on_changed(move |_| {
            counter.fetch_add(1, Ordering::Relaxed);
        })
        .unwrap();

    const THREADS: usize = 8;
    const CALLS: usize = 5_000;
    let handles: Vec<_> = (0..THREADS)
        .map(|thread| {
            std::thread::spawn(move || {
                let clipboard = Clipboard::get();
                for call in 0..CALLS {
                    assert_eq!(clipboard.add(thread as i64, call as i64).unwrap(), (thread + call) as i64);
                    let text = format!("{thread}:{call}");
                    assert_eq!(clipboard.echo(&text).unwrap(), text);
                    if call % 100 == 0 {
                        clipboard.write(&text).unwrap();
                        clipboard.store(&ClipItem { text, ..Default::default() }).unwrap();
                        let _subscription = clipboard.on_cleared(|_| {}).unwrap();
                    }
                }
            })
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    drop(subscription);
    let writes = THREADS * CALLS / 100;
    assert_eq!(clipboard.change_count().unwrap() as usize, writes);
    assert_eq!(delivered.load(Ordering::Relaxed), writes);
    assert_eq!(clipboard.items(None).unwrap().len(), writes);
    // Every concurrent subscribe and unsubscribe of `cleared` balanced out.
    let hooks = clipboard.hooks().unwrap();
    let starts = hooks.iter().filter(|h| *h == "start:cleared").count();
    let stops = hooks.iter().filter(|h| *h == "stop:cleared").count();
    assert_eq!(starts, stops);
}
