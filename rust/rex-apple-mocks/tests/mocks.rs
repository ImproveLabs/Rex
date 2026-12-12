//! The crate's code against mocks of its Swift modules: no Swift is built or linked (`rex`'s `mock` feature). Each
//! module answers with the mock the test installed, for sync, async, `@MainActor`, closure and event members alike; a
//! member the mock leaves out, or a module with no mock, fails with `ERR_REX_NOT_MOCKED`.
//!
//! The cases run in order in one test; `tests/parallel.rs` shows tests with mocks of their own running side by side.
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
    // The lock other tests' mocks hold, so none is installed while this one checks the module with no mock.
    let _exclusive = rex::mock::exclusive();
    // No mock yet: the call fails, naming the module and member, instead of reaching for Swift.
    let error = Shapes::get().describe(&Shape::Empty).unwrap_err();
    assert_eq!(error.code, "ERR_REX_NOT_MOCKED");
    assert_eq!(error.message, "Rex module 'Shapes': 'describe' is not mocked");

    let calls = Arc::new(Mutex::new(Vec::new()));
    let _mock = Shapes::mock(FakeShapes { calls: calls.clone() });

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
    let _mock = MainThread::mock(FakeMainThread);
    assert_eq!(MainThread::get().peek_title_now().unwrap(), "mocked");
    assert_eq!(rex::block_on(MainThread::get().peek_title()).unwrap(), "mocked");
    assert_eq!(rex::block_on(MainThread::get().set_title("hi")).unwrap(), "HI");

    // A second mock replaces the first.
    struct Quiet;
    impl ShapesMock for Quiet {}
    let _mock = Shapes::mock(Quiet);
    assert_eq!(Shapes::get().describe(&Shape::Circle(1.0)).unwrap_err().code, "ERR_REX_NOT_MOCKED");

    // A dropped closure answers as it would to Swift.
    let dropped = rex::Closure::new(|shape: Shape| shape);
    dropped.revoke();
    assert_eq!(dropped.call((Shape::Empty,)).unwrap_err().code, "ERR_REX_CLOSURE_DROPPED");
}

/// A mock of `Handles`, whose members pass platform objects: it keeps the one it's given and hands it back.
#[derive(Default)]
struct FakeHandles {
    kept: Mutex<Option<rex::SharedRef>>,
}

impl HandlesMock for FakeHandles {
    fn hold(&self, token: Option<&rex::SharedRef>) -> rex::Result<()> {
        *self.kept.lock().unwrap() = token.cloned();
        Ok(())
    }

    fn held_token(&self) -> rex::Result<Option<rex::SharedRef>> {
        Ok(self.kept.lock().unwrap().clone())
    }

    fn with_token(&self, _name: &str, r#use: &rex::Closure<(rex::SharedRef,), String>) -> rex::Result<String> {
        let token = self.kept.lock().unwrap().clone().expect("a held token");
        r#use.call((token,))
    }
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFStringCreateWithCString(
        allocator: *const std::ffi::c_void,
        text: *const i8,
        encoding: u32,
    ) -> *mut std::ffi::c_void;
}

#[test]
fn a_mock_keeps_and_returns_platform_objects() {
    let _mock = Handles::mock(FakeHandles::default());
    // An object the test makes itself, as a mock would: any Objective-C or Core Foundation object.
    let object = unsafe { CFStringCreateWithCString(std::ptr::null(), c"token".as_ptr(), 0x0800_0100) };
    let token = unsafe { rex::SharedRef::from_retained(object) }.unwrap();
    Handles::get().hold(Some(&token)).unwrap();
    assert_eq!(Handles::get().held_token().unwrap().map(|r| r.as_ptr()), Some(token.as_ptr()));
    let seen = rex::Closure::new(|held: rex::SharedRef| format!("{:p}", held.as_ptr()));
    assert_eq!(Handles::get().with_token("any", &seen).unwrap(), format!("{:p}", token.as_ptr()));
    assert_eq!(Handles::get().make_token("a").unwrap_err().code, "ERR_REX_NOT_MOCKED");
    // Events carry one too.
    let heard = Arc::new(Mutex::new(None));
    let sink = heard.clone();
    let subscription = Handles::get().on_token(move |payload| *sink.lock().unwrap() = payload.ok()).unwrap();
    Handles::get().emit_token(token.clone());
    drop(subscription);
    assert_eq!(heard.lock().unwrap().as_ref().map(|r| r.as_ptr()), Some(token.as_ptr()));
}
