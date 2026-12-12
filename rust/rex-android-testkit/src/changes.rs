//! A type that Rust declares and the Kotlin `Changes` module uses. The build script writes its Kotlin
//! (`android/rex-test/src/main/kotlin/rex/test/Changes.kt`) and its Rust codec (`changes_rex.rs`) from this file
//! (`rex_codegen::sync_kotlin_types`), and the generated bindings use it as it is. JavaScript can't tell its cases
//! apart (two with the same fields, two carrying an `i32`, an optional single value), so its Kotlin is a
//! `@RexUnion`, and the members and event that use it are `@RustOnly`.

/// What happened to a window. Its doc comments carry over into the Kotlin.
#[derive(Debug, Clone, PartialEq)]
pub enum Change {
    /// A window opened.
    Opened {
        /// The window's id.
        id: i32,
        title: String,
    },
    /// An app launched into a window: the same fields as `Opened`.
    Launched {
        id: i32,
        title: String,
    },
    Placed {
        /// Where, or nowhere yet.
        at: Option<f64>,
    },
    Count(i32),
    Total(i32),
    Closed,
}

/// Rex: the `Changes` scenario. A `Change` crosses through each kind of member and back, every case once.
pub fn report(host: &rex::android::Host) -> String {
    use std::fmt::Write;
    use std::sync::{Arc, Mutex};
    let mut out = String::new();
    let changes = crate::generated::Changes::bind(host).expect("bind");
    let all = [
        Change::Opened { id: 1, title: "a".into() },
        Change::Launched { id: 1, title: "a".into() },
        Change::Placed { at: Some(0.5) },
        Change::Placed { at: None },
        Change::Count(3),
        Change::Total(3),
        Change::Closed,
    ];
    let heard = Arc::new(Mutex::new(Vec::new()));
    let sink = heard.clone();
    let subscription = changes.on_change(move |change| sink.lock().unwrap().push(change.ok())).expect("subscribe");
    // The closure answers with the next case, so the case Kotlin passes it and the one it returns both count.
    let through = rex::Closure::new_in(host, |change: Change| match change {
        Change::Count(n) => Change::Total(n + 1),
        other => other,
    });
    for change in &all {
        let echoed = changes.echo(change);
        let relayed = changes.relay(change, &through);
        changes.set_last(Some(change)).expect("set last");
        let last = changes.last();
        changes.announce(change).expect("announce");
        let heard = heard.lock().unwrap().pop().flatten();
        let expected_relay = match change {
            Change::Count(n) => Change::Total(n + 1),
            other => other.clone(),
        };
        let ok = echoed.as_ref().ok() == Some(change)
            && relayed.as_ref().ok() == Some(&expected_relay)
            && last.as_ref().ok() == Some(&Some(change.clone()))
            && heard.as_ref() == Some(change);
        let _ = writeln!(out, "{change:?}: {}", if ok { "ok" } else { "FAILED" });
        if !ok {
            let _ = writeln!(out, "  echo {echoed:?} relay {relayed:?} last {last:?} heard {heard:?}");
        }
    }
    // Every event at once, through the events trait: one subscription, dropped once.
    struct Heard(Arc<Mutex<Vec<Change>>>);
    impl crate::generated::ChangesEvents for Heard {
        fn change(&self, change: Change) {
            self.0.lock().unwrap().push(change);
        }
    }
    let all = Arc::new(Mutex::new(Vec::new()));
    let subscribed = changes.subscribe_all(Heard(all.clone())).expect("subscribe all");
    changes.announce(&Change::Count(9)).expect("announce");
    drop(subscribed);
    changes.announce(&Change::Count(10)).expect("announce");
    let _ = writeln!(out, "subscribe_all heard: {:?}", all.lock().unwrap());

    changes.set_last(None).expect("clear last");
    let _ = writeln!(out, "last cleared: {:?}", changes.last().map_err(|e| e.code));
    drop(subscription);
    out
}
