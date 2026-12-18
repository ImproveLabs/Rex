//! Rust calls the Swift `Clipboard` module through the generated API. Each file under `tests/` is
//! its own process, so it has its own instance of the module.
use rexc::ErrorKind;
use rexc_apple_fixture::*;

#[test]
fn calls() -> rexc::Result<()> {
    let clipboard = Clipboard::get();

    // Sync, primitives (direct C ABI).
    assert_eq!(clipboard.add(2, 40)?, 42);
    assert_eq!(clipboard.add(i64::MAX, 0)?, i64::MAX);
    assert_eq!(clipboard.scale(1.5, 4.0)?, 6.0);

    // Strings and optionals.
    assert_eq!(clipboard.read()?, None);
    clipboard.write("héllo, wörld ✓")?;
    assert_eq!(clipboard.read()?.as_deref(), Some("héllo, wörld ✓"));
    assert_eq!(clipboard.echo("")?, "");
    let long = "x".repeat(100_000);
    assert_eq!(clipboard.echo(&long)?, long);

    // Records, arrays and optionals inside records.
    let first = ClipItem { text: "a".into(), tags: vec!["red".into(), "big".into()], pinned: true, score: Some(0.5) };
    let second = ClipItem { text: "b".into(), tags: vec!["blue".into()], pinned: false, score: None };
    assert_eq!(clipboard.store(&first)?, 1);
    assert_eq!(clipboard.store(&second)?, 2);
    assert_eq!(clipboard.items(None)?, vec![first.clone(), second.clone()]);
    assert_eq!(clipboard.items(Some("red"))?, vec![first.clone()]);
    assert_eq!(clipboard.items(Some("none"))?, vec![]);

    // Enums by raw value.
    assert_eq!(clipboard.format("<b>")?, ClipFormat::Rich);
    assert_eq!(clipboard.format("b")?, ClipFormat::Plain);

    // Properties.
    assert!(clipboard.ready()?);
    assert_eq!(clipboard.change_count()?, 1);

    // A thrown error keeps the code that JavaScript would see.
    assert_eq!(clipboard.must_read()?, "héllo, wörld ✓");
    clipboard.clear_and_notify()?;
    let error = clipboard.must_read().unwrap_err();
    assert_eq!(error.kind, ErrorKind::Thrown);
    assert_eq!(error.code, "ERR_CLIPBOARD_EMPTY");
    assert_eq!(error.message, "The clipboard is empty");
    assert!(
        matches!(ClipboardError::of(&error), Some(ClipboardError::Empty { message, attempts: 1 }) if message == "The clipboard is empty")
    );
    Ok(())
}

#[test]
fn every_module_binds() {
    for result in [
        rexc_counter::Adder::try_get().map(|_| ()),
        BuildInfo::try_get().map(|_| ()),
        Callbacks::try_get().map(|_| ()),
        Clipboard::try_get().map(|_| ()),
        Handles::try_get().map(|_| ()),
        Inventory::try_get().map(|_| ()),
        MainThread::try_get().map(|_| ()),
        RexcBuffers::try_get().map(|_| ()),
        Shapes::try_get().map(|_| ()),
    ] {
        result.unwrap_or_else(|error| panic!("{error}"));
    }
}
