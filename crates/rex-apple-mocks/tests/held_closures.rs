//! A mock of a Swift module that keeps the closure its caller passed, as Swift keeps an `@escaping` closure: it
//! holds it past the call (`Closure::hold`) and calls it later from another thread, with typed arguments and
//! results. The owner dropping its `Closure` revokes it for the mock as for Swift; a detached one lives until the
//! mock lets go.
use rex_apple_mocks::*;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

/// `transform` keeps the change it was given; `roundTrip` later applies it on a thread of its own.
#[derive(Default)]
struct KeepingShapes {
    change: Mutex<Option<rex::HeldClosure<(Shape,), Shape>>>,
    scale: Mutex<Option<rex::HeldClosure<(Shape, f64), Shape>>>,
    tag: Mutex<Option<rex::HeldClosure<(i64,), String>>>,
}

impl ShapesMock for KeepingShapes {
    fn transform(&self, shape: &Shape, change: &rex::Closure<(Shape,), Shape>) -> rex::Result<Shape> {
        *self.change.lock().unwrap() = Some(change.hold());
        Ok(shape.clone())
    }

    fn round_trip(&self, shape: &Shape) -> rex::Result<Shape> {
        let Some(change) = self.change.lock().unwrap().clone() else { return Ok(shape.clone()) };
        let shape = shape.clone();
        std::thread::spawn(move || change.call((shape,))).join().unwrap()
    }

    fn all(&self, _shapes: &[Shape]) -> rex::Result<Vec<Shape>> {
        // Lets go of the kept closure, as Swift releasing it.
        self.change.lock().unwrap().take();
        Ok(Vec::new())
    }

    fn install_handlers(
        &self,
        scale: &rex::Closure<(Shape, f64), Shape>,
        tag: &rex::Closure<(i64,), String>,
    ) -> rex::Result<()> {
        *self.scale.lock().unwrap() = Some(scale.hold());
        *self.tag.lock().unwrap() = Some(tag.hold());
        Ok(())
    }

    fn describe(&self, shape: &Shape) -> rex::Result<String> {
        let Some(scale) = self.scale.lock().unwrap().clone() else {
            return Err(rex::Error::new("ERR_REX_NOT_INSTALLED", "'Shapes.handlers' is not installed"));
        };
        let Some(tag) = self.tag.lock().unwrap().clone() else {
            return Err(rex::Error::new("ERR_REX_NOT_INSTALLED", "'Shapes.handlers' is not installed"));
        };
        let scaled = scale.call((shape.clone(), 2.0))?;
        let label = tag.call((42,))?;
        Ok(format!("{label}:{scaled:?}"))
    }
}

struct DropFlag(Arc<AtomicBool>);

impl Drop for DropFlag {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

#[test]
fn a_mock_keeps_a_closure_and_calls_it_later_from_another_thread() {
    let _mock = Shapes::mock(KeepingShapes::default());
    let module = Shapes::get();

    let caller = std::thread::current().id();
    let ran_elsewhere = Arc::new(AtomicBool::new(false));
    let seen = ran_elsewhere.clone();
    let grow = rex::Closure::new(move |shape: Shape| {
        seen.store(std::thread::current().id() != caller, Ordering::SeqCst);
        match shape {
            Shape::Circle(radius) => Shape::Circle(radius * 2.0),
            other => other,
        }
    });
    assert_eq!(module.transform(&Shape::Circle(1.0), &grow).unwrap(), Shape::Circle(1.0));
    assert_eq!(module.round_trip(&Shape::Circle(2.0)).unwrap(), Shape::Circle(4.0));
    assert!(ran_elsewhere.load(Ordering::SeqCst));

    // The owner drops it: the mock's later call fails as Swift's would.
    drop(grow);
    let error = module.round_trip(&Shape::Circle(2.0)).unwrap_err();
    assert_eq!((error.kind(), error.code.as_str()), (rex::ErrorKind::ClosureDropped, "ERR_REX_CLOSURE_DROPPED"));

    // Detached: the mock keeps it alive, and the Rust function is freed when the mock lets go.
    let freed = Arc::new(AtomicBool::new(false));
    let flag = DropFlag(freed.clone());
    let empty = rex::Closure::new(move |_: Shape| {
        let _ = &flag;
        Shape::Empty
    });
    module.transform(&Shape::Empty, &empty).unwrap();
    empty.detach();
    assert_eq!(module.round_trip(&Shape::Circle(1.0)).unwrap(), Shape::Empty);
    assert!(!freed.load(Ordering::SeqCst));
    module.all(&[]).unwrap();
    assert!(freed.load(Ordering::SeqCst));

    // An async closure held the same way, awaited on another thread, then revoked by its owner.
    let doubled = rex::AsyncClosure::new(|x: i32| async move { Ok(x * 2) });
    let held = doubled.hold();
    let again = held.clone();
    assert_eq!(std::thread::spawn(move || rex::block_on(again.call((21,)))).join().unwrap().unwrap(), 42);
    drop(doubled);
    assert!(held.is_revoked());
    assert_eq!(rex::block_on(held.call((1,))).unwrap_err().code, "ERR_REX_CLOSURE_DROPPED");

    // Installed closures: `install_handlers` detaches on Ok(()), so the mock's held closures stay alive without a
    // manual `detach()` and drop when replaced.
    assert_eq!(module.describe(&Shape::Circle(1.0)).unwrap_err().code, "ERR_REX_NOT_INSTALLED");
    let first_dropped = Arc::new(AtomicBool::new(false));
    {
        let flag = DropFlag(first_dropped.clone());
        module
            .install_handlers(
                rex::Closure::new(move |shape: Shape, factor: f64| {
                    let _ = &flag;
                    match shape {
                        Shape::Circle(r) => Shape::Circle(r * factor),
                        other => other,
                    }
                }),
                rex::Closure::new(|n: i64| format!("#{n}")),
            )
            .unwrap();
    }
    assert!(!first_dropped.load(Ordering::SeqCst));
    assert_eq!(module.describe(&Shape::Circle(3.0)).unwrap(), "#42:Circle(6.0)");
    // Reinstall drops the previous held closure.
    module
        .install_handlers(rex::Closure::new(|shape: Shape, _: f64| shape), rex::Closure::new(|n: i64| format!("v2:{n}")))
        .unwrap();
    assert!(first_dropped.load(Ordering::SeqCst));
    assert_eq!(module.describe(&Shape::Circle(3.0)).unwrap(), "v2:42:Circle(3.0)");
}
