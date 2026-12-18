//! The Swift fixture was built in the language mode this run asked for: `REXC_SWIFT_LANGUAGE_MODE=5` (as
//! `rexc-apple/scripts/check-swift5.mjs` sets it) builds it in Swift 5 mode, else Swift 6. With 5, every other test
//! of this crate runs against Swift 5 expansions of Rexc's macros.
use rexc_apple_fixture::BuildInfo;

#[test]
fn the_fixture_was_built_in_the_requested_language_mode() {
    let expected = if std::env::var("REXC_SWIFT_LANGUAGE_MODE").is_ok_and(|mode| mode == "5") { 5 } else { 6 };
    assert_eq!(BuildInfo::get().swift_language_mode().unwrap(), expected);
}
