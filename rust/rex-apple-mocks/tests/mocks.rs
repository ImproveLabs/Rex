//! The crate's code against mocks of its Swift modules: no Swift is built or linked (`rex`'s `mock` feature). Each
//! module answers with the mock the test installed, for sync, async, `@MainActor`, closure and event members alike; a
//! member the mock leaves out, or a module with no mock, fails with `ERR_REX_NOT_MOCKED`.
//!
//! A mock is per process, as the module it stands for is, so the cases run in order in one test.
use rex_apple_mocks::*;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};

/// A mock that answers a few members of `Shapes` and records what it was asked.
struct FakeShapes {
    calls: Arc<Mutex<Vec<String>>>,
}

impl ShapesMock for FakeShapes {
    fn describe(&self, shape: &Shape) -> rex::Result<String> {
        self.calls.lock().unwrap().push("describe".into());
        Ok(match shape {
            Shape::Circle(radius) => format!("a circle of {radius}"),
            Shape::Empty => return Err(rex::Error::new("ERR_EMPTY", "nothing to describe")),
            _ => "something".into(),
        })
    }

    fn transform(&self, shape: &Shape, change: &rex::Closure<(Shape,), Shape>) -> rex::Result<Shape> {
        // As Swift would: call the Rust closure the caller passed.
        change.call((shape.clone(),))
    }

    fn later(&self, shape: &Shape) -> rex::AsyncCall<Shape> {
        let shape = shape.clone();
        rex::AsyncCall::from_future(async move { Ok(shape) })
    }

    fn announce(&self, shape: &Shape) -> rex::Result<()> {
        Shapes::get().emit_drawn(shape.clone());
        Ok(())
    }
}

struct FakeMainThread;

impl MainThreadMock for FakeMainThread {
    fn peek_title(&self) -> rex::Result<String> {
        Ok("mocked".into())
    }

    fn set_title(&self, title: &str) -> rex::AsyncCall<String> {
        rex::AsyncCall::ready(Ok(title.to_uppercase()))
    }
}

#[test]
fn the_crate_runs_against_mocks_of_its_swift_modules() {
    // No mock yet: the call fails, naming the module and member, instead of reaching for Swift.
    let error = Shapes::get().describe(&Shape::Empty).unwrap_err();
    assert_eq!(error.code, "ERR_REX_NOT_MOCKED");
    assert_eq!(error.message, "Rex module 'Shapes': 'describe' is not mocked");

    let calls = Arc::new(Mutex::new(Vec::new()));
    Shapes::mock(FakeShapes { calls: calls.clone() });

    // Sync members, a thrown error, and a member the mock leaves out.
    assert_eq!(
        describe_all(&[Shape::Circle(2.0), Shape::Dot(Point { x: 1.0, y: 1.0 })]).unwrap(),
        ["a circle of 2", "something"]
    );
    assert_eq!(Shapes::get().describe(&Shape::Empty).unwrap_err().code, "ERR_EMPTY");
    assert_eq!(calls.lock().unwrap().len(), 3);
    let error = Shapes::get().all(&[]).unwrap_err();
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("ERR_REX_NOT_MOCKED", "Rex module 'Shapes': 'all' is not mocked")
    );

    // A closure the mock calls back.
    assert_eq!(grow(&Shape::Circle(1.5)).unwrap(), Shape::Circle(3.0));

    // An async member, and one the mock leaves out.
    assert_eq!(rex::block_on(Shapes::get().later(&Shape::Empty)).unwrap(), Shape::Empty);
    assert_eq!(rex::block_on(MainThread::get().current_title()).unwrap_err().code, "ERR_REX_NOT_MOCKED");

    // Events: the mock sends one when asked to announce; dropping the subscription stops delivery.
    let (subscription, count) = count_drawn().unwrap();
    Shapes::get().announce(&Shape::Circle(1.0)).unwrap();
    Shapes::get().emit_drawn(Shape::Empty);
    assert_eq!(count.load(Ordering::SeqCst), 2);
    drop(subscription);
    Shapes::get().emit_drawn(Shape::Empty);
    assert_eq!(count.load(Ordering::SeqCst), 2);

    // A synchronous `@MainActor` member: both forms answer with the mock, on any thread.
    MainThread::mock(FakeMainThread);
    assert_eq!(MainThread::get().peek_title_now().unwrap(), "mocked");
    assert_eq!(rex::block_on(MainThread::get().peek_title()).unwrap(), "mocked");
    assert_eq!(rex::block_on(MainThread::get().set_title("hi")).unwrap(), "HI");

    // A second mock replaces the first.
    struct Quiet;
    impl ShapesMock for Quiet {}
    Shapes::mock(Quiet);
    assert_eq!(Shapes::get().describe(&Shape::Circle(1.0)).unwrap_err().code, "ERR_REX_NOT_MOCKED");

    // A dropped closure answers as it would to Swift.
    let dropped = rex::Closure::new(|shape: Shape| shape);
    dropped.revoke();
    assert_eq!(dropped.call((Shape::Empty,)).unwrap_err().code, "ERR_REX_CLOSURE_DROPPED");
}
