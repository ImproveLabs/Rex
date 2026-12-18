use crate::{ActivityServices, Point, RexcTest};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

/// The centre of `points`, greeted by name.
pub fn greet_centre(points: &[Point]) -> rexc::Result<String> {
    // `&module` borrows the handle `try_get` returns, which has one shape on every backend (`rexc::Bound`).
    let module = RexcTest::try_get()?;
    greet_centre_with(&module, points)
}

/// The centre of `points`, greeted by name, through a module the caller already has.
pub fn greet_centre_with(module: &RexcTest, points: &[Point]) -> rexc::Result<String> {
    let centre = module.centroid(points)?;
    module.greet(&format!("({}, {})", centre.x, centre.y))
}

/// Adds one to the module's counter property; returns the new value.
pub fn bump() -> rexc::Result<i32> {
    let module = RexcTest::get();
    let next = module.counter()? + 1;
    module.set_counter(next)?;
    Ok(next)
}

/// Twice `x`, doubled by a Rust closure the module calls.
pub fn twice_doubled(x: i32) -> rexc::Result<i32> {
    let double = rexc::Closure::new(|value: i32| value * 2);
    RexcTest::get().twice(&double, x)
}

/// What the module answers later, plus one.
pub async fn later_plus_one(x: i32) -> rexc::Result<i32> {
    Ok(RexcTest::get().double_later(x, 10).await? + 1)
}

/// Counts the module's ticks with a label until the subscription is dropped.
pub fn count_ticks() -> rexc::Result<(rexc::Subscription, Arc<AtomicUsize>)> {
    let count = Arc::new(AtomicUsize::new(0));
    let seen = count.clone();
    let subscription = RexcTest::get().on_tick(move |tick| {
        if tick.is_ok_and(|tick| !tick.label.is_empty()) {
            seen.fetch_add(1, Ordering::SeqCst);
        }
    })?;
    Ok((subscription, count))
}

/// Each live activity with the module's description of it.
pub fn describe_activities() -> rexc::Result<Vec<(rexc::ActivityId, String)>> {
    let services = ActivityServices::get();
    services.activities()?.into_iter().map(|id| Ok((id, services.describe(id)?))).collect()
}
