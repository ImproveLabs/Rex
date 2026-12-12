//! Types that Rust declares and the Kotlin `Changes` module uses. Their Kotlin is rex-codegen's, from
//! rex-android-mocks' declarations of the same types (`rust/rex-android-mocks/generated/kotlin/rex/test/Types.kt`);
//! the build script writes their Rust codec (`changes_rex.rs`) from this file, and the generated bindings use them as
//! they are. JavaScript can't tell their cases apart (two with the same fields, two carrying an `i32` or the same
//! record, an optional single value), so their Kotlin is a `@RexUnion`, and the members and event that use them are
//! `@RustOnly`.

use rex_shared_types::types::{Anchor, Placement};
use std::collections::HashMap;

/// What happened to a window. Its doc comments carry over into the Kotlin.
#[derive(Debug, Clone, PartialEq, rex::Union)]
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
    /// Two cases holding the same record, and two with the same named field: Rust and Kotlin tell them apart.
    Suspended(WindowId),
    Forget(WindowId),
    Paused {
        reason: String,
    },
    Resumed {
        reason: String,
    },
    /// A union inside a union.
    Answered(Consent),
    /// A union inside a record inside a union.
    Asked(Prompt),
    /// A type another crate declares (`rex-shared-types`), in this file's union and record.
    Moved(Placement),
    Docked {
        to: Anchor,
        from: Option<Anchor>,
    },
    Closed,
}

/// A window's identity, which two cases of `Change` carry.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct WindowId {
    pub value: i32,
}

/// An answer: a union that `Change` and `Prompt` hold.
#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Consent {
    Granted,
    Denied { reason: String, retry: bool },
    Later(i32),
}

/// A question and the answer so far: a record holding a union, optional or not.
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Prompt {
    pub question: String,
    pub consent: Consent,
    pub previous: Option<Consent>,
    pub history: Vec<Consent>,
}

/// Unsigned integers, which Kotlin and JavaScript hold in an `Int` (`u8`, `u16`) or a `Long` (`u32`).
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Sizes {
    pub small: u8,
    pub medium: u16,
    pub large: u32,
    pub maybe: Option<u16>,
    pub many: Vec<u32>,
    pub named: HashMap<String, u8>,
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
        Change::Suspended(WindowId { value: 4 }),
        Change::Forget(WindowId { value: 4 }),
        Change::Paused { reason: "b".into() },
        Change::Resumed { reason: "b".into() },
        Change::Answered(Consent::Granted),
        Change::Answered(Consent::Denied { reason: "no".into(), retry: true }),
        Change::Answered(Consent::Later(5)),
        Change::Asked(Prompt {
            question: "q".into(),
            consent: Consent::Later(6),
            previous: Some(Consent::Denied { reason: "before".into(), retry: false }),
            history: vec![Consent::Granted, Consent::Later(7)],
        }),
        Change::Asked(Prompt { question: "r".into(), consent: Consent::Granted, previous: None, history: vec![] }),
        Change::Moved(Placement { x: 1.0, y: 2.0, anchor: Anchor::Hand { left: false, offset: 0.5 } }),
        Change::Docked { to: Anchor::Window(3), from: Some(Anchor::Room) },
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
    // A union Kotlin declares, holding an `@Union` directly and in a record: the codec is generated from the manifest.
    {
        use crate::generated::{Aim, At, Target, Toward};
        let at = || Target::At(At { x: 1.5, y: -2.0 });
        for aim in [
            Aim::At(Target::Index(3)),
            Aim::At(at()),
            Aim::At(Target::None),
            Aim::Toward(Toward { target: at(), previous: Some(Target::Index(1)), path: vec![Target::None, at()] }),
            Aim::Toward(Toward { target: Target::None, previous: None, path: vec![] }),
            Aim::Away,
        ] {
            let back = changes.aim(&aim);
            let ok = back.as_ref().ok() == Some(&aim);
            let _ = writeln!(out, "{aim:?}: {}", if ok { "ok" } else { "FAILED" });
            if !ok {
                let _ = writeln!(out, "  aim {back:?}");
            }
        }
    }

    // Types another crate declares, through this module's member, closure and event and another Gradle project's
    // module: the bindings take `rex_shared_types::types` as they are.
    {
        let placement = Placement { x: 0.5, y: -1.0, anchor: Anchor::Room };
        let placed = Arc::new(Mutex::new(Vec::new()));
        let sink = placed.clone();
        let listening = changes.on_placed(move |p| sink.lock().unwrap().push(p.ok())).expect("subscribe");
        let back = changes.place(&placement);
        let heard = placed.lock().unwrap().pop().flatten();
        let ok = back.as_ref().ok() == Some(&placement) && heard.as_ref() == Some(&placement);
        let _ = writeln!(out, "place {placement:?}: {}", if ok { "ok" } else { "FAILED" });
        drop(listening);
        let to_hand = rex::Closure::new_in(host, |p: Placement| Anchor::Hand { left: p.x > 0.0, offset: p.y });
        let moved = changes.reanchor(&placement, &to_hand);
        let expected = Placement { anchor: Anchor::Hand { left: true, offset: -1.0 }, ..placement.clone() };
        let ok = moved.as_ref().ok() == Some(&expected);
        let _ = writeln!(out, "reanchor {moved:?}: {}", if ok { "ok" } else { "FAILED" });
        let placements = crate::generated::Placements::bind(host).expect("bind Placements");
        let nudged = placements.nudge(&placement, 2.0);
        let ok = nudged.as_ref().ok() == Some(&Placement { x: 2.5, ..placement.clone() });
        let _ = writeln!(out, "nudge {nudged:?}: {}", if ok { "ok" } else { "FAILED" });
        let anchors = placements.anchors();
        let ok = anchors.as_ref().ok()
            == Some(&vec![Anchor::Room, Anchor::Window(7), Anchor::Hand { left: true, offset: 0.25 }]);
        let _ = writeln!(out, "anchors {anchors:?}: {}", if ok { "ok" } else { "FAILED" });
    }

    // Unsigned integers in a Rust-declared record: every value crosses, and one past the range from Kotlin is refused.
    for sizes in [
        Sizes { small: 0, medium: 0, large: 0, maybe: None, many: vec![], named: HashMap::new() },
        Sizes {
            small: u8::MAX,
            medium: u16::MAX,
            large: u32::MAX,
            maybe: Some(u16::MAX),
            many: vec![0, u32::MAX],
            named: HashMap::from([("top".to_owned(), u8::MAX)]),
        },
    ] {
        let back = changes.sizes(&sizes);
        let ok = back.as_ref().ok() == Some(&sizes);
        let _ = writeln!(out, "sizes {sizes:?}: {}", if ok { "ok" } else { "FAILED" });
    }
    let past = changes.past_sizes().map_err(|e| (e.code, e.message));
    let ok = past == Err(("ERR_REX_DECODE".to_owned(), "256 is out of range for a Rust u8".to_owned()));
    let _ = writeln!(out, "past sizes {past:?}: {}", if ok { "ok" } else { "FAILED" });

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
