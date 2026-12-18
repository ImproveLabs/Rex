use crate::{Shape, Shapes};

/// Describes each shape through the Swift module.
pub fn describe_all(shapes: &[Shape]) -> rexc::Result<Vec<String>> {
    // `&module` borrows the handle `try_get` returns, which has one shape on every backend (`rexc::Bound`).
    let module = Shapes::try_get()?;
    describe_each(&module, shapes)
}

/// Describes each shape through a module the caller already has.
pub fn describe_each(module: &Shapes, shapes: &[Shape]) -> rexc::Result<Vec<String>> {
    shapes.iter().map(|shape| module.describe(shape)).collect()
}

/// Doubles a circle's radius through the module's `transform`, which calls a Rust closure back.
pub fn grow(shape: &Shape) -> rexc::Result<Shape> {
    let double = rexc::Closure::new(|shape: Shape| match shape {
        Shape::Circle(radius) => Shape::Circle(radius * 2.0),
        other => other,
    });
    Shapes::get().transform(shape, &double)
}

/// Counts the shapes the module announces until the subscription is dropped.
pub fn count_drawn() -> rexc::Result<(rexc::Subscription, std::sync::Arc<std::sync::atomic::AtomicUsize>)> {
    let count = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let seen = count.clone();
    let subscription = Shapes::get().on_drawn(move |shape| {
        if shape.is_ok() {
            seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }
    })?;
    Ok((subscription, count))
}
