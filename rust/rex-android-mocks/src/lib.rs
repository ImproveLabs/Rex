//! Code that calls Kotlin Rex modules, and its tests with mocks (`tests/mocks.rs`), which run with `cargo test` on a
//! machine with no JVM: on the Apple backend (a Mac) a Kotlin module's generated API is its mock, feature or not, and
//! `rex`'s `mock` feature makes every module a mock on the Android backend too. Nothing here is written for tests.
#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated {
    pub mod extra;
    pub mod rex_test;
}
pub use generated::extra::{ActivityServices, ActivityServicesMock, Clipboard as ExtraClipboard};
pub use generated::rex_test::*;

/// The modules above, declared in Rust: `generated/` holds their Kotlin Specs and types.
#[allow(dead_code)]
mod declared;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

/// The centre of `points`, greeted by name.
pub fn greet_centre(points: &[Point]) -> rex::Result<String> {
    // `&module` borrows the handle `try_get` returns, which has one shape on every backend (`rex::Bound`).
    let module = RexTest::try_get()?;
    greet_centre_with(&module, points)
}

/// The centre of `points`, greeted by name, through a module the caller already has.
pub fn greet_centre_with(module: &RexTest, points: &[Point]) -> rex::Result<String> {
    let centre = module.centroid(points)?;
    module.greet(&format!("({}, {})", centre.x, centre.y))
}

/// Adds one to the module's counter property; returns the new value.
pub fn bump() -> rex::Result<i32> {
    let module = RexTest::get();
    let next = module.counter()? + 1;
    module.set_counter(next)?;
    Ok(next)
}

/// Twice `x`, doubled by a Rust closure the module calls.
pub fn twice_doubled(x: i32) -> rex::Result<i32> {
    let double = rex::Closure::new(|value: i32| value * 2);
    RexTest::get().twice(&double, x)
}

/// What the module answers later, plus one.
pub async fn later_plus_one(x: i32) -> rex::Result<i32> {
    Ok(RexTest::get().double_later(x, 10).await? + 1)
}

/// Counts the module's ticks with a label until the subscription is dropped.
pub fn count_ticks() -> rex::Result<(rex::Subscription, Arc<AtomicUsize>)> {
    let count = Arc::new(AtomicUsize::new(0));
    let seen = count.clone();
    let subscription = RexTest::get().on_tick(move |tick| {
        if tick.is_ok_and(|tick| !tick.label.is_empty()) {
            seen.fetch_add(1, Ordering::SeqCst);
        }
    })?;
    Ok((subscription, count))
}

/// Each live activity with the module's description of it.
pub fn describe_activities() -> rex::Result<Vec<(rex::ActivityId, String)>> {
    let services = ActivityServices::get();
    services.activities()?.into_iter().map(|id| Ok((id, services.describe(id)?))).collect()
}
