use futures_executor::block_on;
use rexc::ErrorKind;
use rexc_apple_fixture::{Clipboard, ClipboardError};
use std::time::{Duration, Instant};

#[test]
fn async_calls() {
    let clipboard = Clipboard::get();

    // A thrown error with a custom code.
    let error = block_on(clipboard.pick(1)).unwrap_err();
    assert_eq!((error.kind, error.code.as_str()), (ErrorKind::Thrown, "ERR_NOTHING_TO_PICK"));
    assert!(matches!(ClipboardError::of(&error), Some(ClipboardError::NothingToPick { delay_ms: 1 })));
    assert_eq!(error.message, "Nothing to pick");

    // Success.
    clipboard.write("picked").unwrap();
    assert_eq!(block_on(clipboard.pick(5)).unwrap(), "picked");

    // An async function without a result.
    block_on(clipboard.clear()).unwrap();
    assert_eq!(clipboard.read().unwrap(), None);

    // Cancellation: dropping the future cancels the Swift task, which stops waiting.
    clipboard.write("again").unwrap();
    assert_eq!(clipboard.cancellations().unwrap(), 0);
    let started = Instant::now();
    let call = clipboard.pick(10_000);
    std::thread::sleep(Duration::from_millis(50));
    drop(call);
    let deadline = Instant::now() + Duration::from_secs(5);
    while clipboard.cancellations().unwrap() == 0 {
        assert!(Instant::now() < deadline, "the Swift task wasn't cancelled");
        std::thread::sleep(Duration::from_millis(2));
    }
    assert!(started.elapsed() < Duration::from_secs(5));
    assert_eq!(clipboard.cancellations().unwrap(), 1);

    // Many calls in flight at once, completed on Swift's threads.
    let calls: Vec<_> = (0..200).map(|_| clipboard.pick(1)).collect();
    for call in calls {
        assert_eq!(block_on(call).unwrap(), "again");
    }
}
