//! `@Event` delivery to Rust, and the one listener count that decides the module's hooks. Without
//! JavaScript in the process, JavaScript's listeners are reported the way the Expo adapter reports
//! them (`simulate_java_script_listener`).
use rexc_apple_fixture::{Clipboard, ClipboardChange};
use std::sync::{Arc, Mutex};

#[test]
fn events_and_hooks() {
    let clipboard = Clipboard::get();
    assert!(clipboard.hooks().unwrap().is_empty());

    // Delivery: the payload record arrives on the sending thread, in order.
    let received = Arc::new(Mutex::new(Vec::new()));
    let sink = received.clone();
    let subscription = clipboard.on_changed(move |change| sink.lock().unwrap().push(change.unwrap())).unwrap();
    clipboard.write("one").unwrap();
    clipboard.write("two").unwrap();
    assert_eq!(
        *received.lock().unwrap(),
        vec![ClipboardChange { text: "one".into(), count: 1 }, ClipboardChange { text: "two".into(), count: 2 }]
    );
    // Rust first: Rust's subscription started the event.
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed"]);

    // JavaScript joins and leaves while Rust stays: no hook.
    clipboard.simulate_java_script_listener("changed", true).unwrap();
    clipboard.simulate_java_script_listener("changed", false).unwrap();
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed"]);

    // JavaScript joins, then Rust leaves while JavaScript stays: no hook; JavaScript leaves: stop.
    clipboard.simulate_java_script_listener("changed", true).unwrap();
    drop(subscription);
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed"]);
    clipboard.write("unheard by Rust").unwrap();
    assert_eq!(received.lock().unwrap().len(), 2);
    clipboard.simulate_java_script_listener("changed", false).unwrap();
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed", "stop:changed"]);

    // JavaScript first, then Rust joins and JavaScript leaves: the event stays started until Rust leaves.
    clipboard.simulate_java_script_listener("changed", true).unwrap();
    let second = clipboard.on_changed(|_| {}).unwrap();
    clipboard.simulate_java_script_listener("changed", false).unwrap();
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed", "stop:changed", "start:changed"]);
    drop(second);
    assert_eq!(clipboard.hooks().unwrap(), vec!["start:changed", "stop:changed", "start:changed", "stop:changed"]);

    // An event without a payload, and two Rust listeners of one event count once.
    let cleared = Arc::new(Mutex::new(0));
    let (a, b) = (cleared.clone(), cleared.clone());
    let first = clipboard.on_cleared(move |_| *a.lock().unwrap() += 1).unwrap();
    let second = clipboard.on_cleared(move |_| *b.lock().unwrap() += 10).unwrap();
    clipboard.clear_and_notify().unwrap();
    assert_eq!(*cleared.lock().unwrap(), 11);
    drop(first);
    drop(second);
    assert_eq!(clipboard.hooks().unwrap()[4..], ["start:cleared".to_string(), "stop:cleared".to_string()]);
}
