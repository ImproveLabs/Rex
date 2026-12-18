//! The one Rust call site that compiles for both platforms (rust/rexc-counter), run here against Swift's `Adder`. The
//! same function runs against Kotlin's `AdderModule` in packages/dev/improve/rexc/android/rexc-test (CoexistenceTest).
use rexc_apple_fixture as _;

#[test]
fn the_shared_call_site_calls_swift() {
    assert_eq!(rexc_counter::sum(), Ok(3));
    assert_eq!(rexc_counter::Adder::get().add(i32::MAX, 1), Ok(i32::MIN));
}
