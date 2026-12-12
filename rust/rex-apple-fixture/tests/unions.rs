//! Rust passes Swift `@RexUnion` enums to the `Shapes` module and gets them back: each kind of case, in each position
//! a value takes.
use rex_apple_fixture::*;
use std::sync::{Arc, Mutex};

fn every_shape() -> Vec<Shape> {
    let a = Point { x: 1.0, y: 2.0 };
    let b = Point { x: -3.5, y: 4.0 };
    vec![
        Shape::Empty,
        Shape::Circle(2.5),
        Shape::Dot(a.clone()),
        Shape::Segment(Segment { from: a.clone(), to: b.clone() }),
        Shape::Polygon(vec![a, b]),
        Shape::Nested(Length::Points(12.0)),
        Shape::Nested(Length::Named("large".into())),
    ]
}

#[test]
fn swift_reads_each_case_rust_writes() -> rex::Result<()> {
    let shapes = Shapes::get();
    let described: Vec<String> =
        every_shape().iter().map(|shape| shapes.describe(shape)).collect::<rex::Result<_>>()?;
    assert_eq!(
        described,
        [
            "empty",
            "circle 2.5",
            "dot 1.0,2.0",
            "segment 1.0,2.0 -3.5,4.0",
            "polygon of 2",
            "nested 12.0pt",
            "nested large",
        ]
    );
    Ok(())
}

#[test]
fn unions_cross_both_ways_in_every_position() -> rex::Result<()> {
    let shapes = Shapes::get();
    for shape in every_shape() {
        assert_eq!(shapes.round_trip(&shape)?, shape);
    }
    assert_eq!(shapes.all(&every_shape())?, every_shape());
    assert_eq!(shapes.first(&[])?, None);
    assert_eq!(shapes.first(&every_shape()[3..])?, Some(every_shape()[3].clone()));

    // A Rust closure that Swift calls with a union and that returns one.
    let grow = rex::Closure::try_new(|shape: Shape| match shape {
        Shape::Circle(radius) => Ok(Shape::Circle(radius * 2.0)),
        other => Ok(other),
    });
    assert_eq!(shapes.transform(&Shape::Circle(1.5), &grow)?, Shape::Circle(3.0));

    // An async result.
    assert_eq!(rex::block_on(shapes.later(&Shape::Empty))?, Shape::Empty);
    Ok(())
}

#[test]
fn an_event_carries_a_union() -> rex::Result<()> {
    let shapes = Shapes::get();
    let seen = Arc::new(Mutex::new(Vec::new()));
    let sink = seen.clone();
    let subscription = shapes.on_drawn(move |shape| sink.lock().unwrap().push(shape.unwrap()))?;
    shapes.announce(&Shape::Dot(Point { x: 0.5, y: 0.25 }))?;
    drop(subscription);
    assert_eq!(*seen.lock().unwrap(), [Shape::Dot(Point { x: 0.5, y: 0.25 })]);
    Ok(())
}
