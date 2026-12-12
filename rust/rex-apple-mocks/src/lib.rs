//! Code that calls Swift Rex modules, and its tests with mocks (`tests/mocks.rs`), which run with `cargo test` on a
//! machine where the Swift half was never built: `rex`'s `mock` feature makes each generated module call a Rust
//! `<Module>Mock` instead of its vtable, so nothing links Swift.
#[allow(dead_code, unused, non_snake_case, clippy::all)]
mod generated;
pub use generated::*;

/// The modules above, declared in Rust: `generated/` holds their Swift Specs and types.
#[allow(dead_code)]
mod declared;

/// Describes each shape through the Swift module.
pub fn describe_all(shapes: &[Shape]) -> rex::Result<Vec<String>> {
    // `&module` borrows the handle `try_get` returns, which has one shape on every backend (`rex::Bound`).
    let module = Shapes::try_get()?;
    describe_each(&module, shapes)
}

/// Describes each shape through a module the caller already has.
pub fn describe_each(module: &Shapes, shapes: &[Shape]) -> rex::Result<Vec<String>> {
    shapes.iter().map(|shape| module.describe(shape)).collect()
}

/// Doubles a circle's radius through the module's `transform`, which calls a Rust closure back.
pub fn grow(shape: &Shape) -> rex::Result<Shape> {
    let double = rex::Closure::new(|shape: Shape| match shape {
        Shape::Circle(radius) => Shape::Circle(radius * 2.0),
        other => other,
    });
    Shapes::get().transform(shape, &double)
}

/// Counts the shapes the module announces until the subscription is dropped.
pub fn count_drawn() -> rex::Result<(rex::Subscription, std::sync::Arc<std::sync::atomic::AtomicUsize>)> {
    let count = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let seen = count.clone();
    let subscription = Shapes::get().on_drawn(move |shape| {
        if shape.is_ok() {
            seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }
    })?;
    Ok((subscription, count))
}
