//! The one Rust call site that compiles for both platforms (rust/rex-counter), run here against Swift's `Adder`. The
//! same function runs against Kotlin's `AdderModule` in packages/dev/improve/rex/android/rex-test (CoexistenceTest).
use rex_apple_fixture as _;

#[test]
fn the_shared_call_site_calls_swift() {
    assert_eq!(rex_counter::sum(), Ok(3));
    assert_eq!(rex_counter::Adder::get().add(i32::MAX, 1), Ok(i32::MIN));
}
