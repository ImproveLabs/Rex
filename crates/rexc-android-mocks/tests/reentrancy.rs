//! Two-level re-entrancy under mocks, as `ReentrancyTest` runs it against Kotlin: the platform side (here the mock)
//! calls the handler the code under test installed; inside it, that code calls a member; the member calls the same
//! handler again; both return. For a plain closure and for one whose parameter is a primitive `fun interface`.
use rexc_android_mocks::*;
use std::sync::{Arc, Mutex};

/// Keeps the installed handlers, as the Kotlin module does, and calls them back from `pressKey`/`pressPrimitive`.
#[derive(Default)]
struct Handlers {
    key: Mutex<Option<rexc::HeldClosure<(KeyEvent,), bool>>>,
    primitive: Mutex<Option<rexc::HeldClosure<(i32,), i32>>>,
}

/// The mock; the test keeps the same [`Handlers`] to make the platform's first call.
struct Keys(Arc<Handlers>);

impl RexcTestMock for Keys {
    fn on_key(&self, handler: &rexc::Closure<(KeyEvent,), bool>) -> rexc::Result<()> {
        *self.0.key.lock().unwrap() = Some(handler.hold());
        Ok(())
    }

    // The handler is cloned out and the lock released before calling it: the call re-enters this member.
    fn press_key(&self, code: i32) -> rexc::Result<bool> {
        let Some(handler) = self.0.key.lock().unwrap().clone() else { return Ok(false) };
        handler.call((KeyEvent { code, name: format!("key {code}") },))
    }

    fn on_primitive(&self, handler: &rexc::Closure<(i32,), i32>) -> rexc::Result<()> {
        *self.0.primitive.lock().unwrap() = Some(handler.hold());
        Ok(())
    }

    fn press_primitive(&self, code: i32) -> rexc::Result<i32> {
        let Some(handler) = self.0.primitive.lock().unwrap().clone() else { return Ok(-1) };
        handler.call((code,))
    }
}

#[test]
fn a_handler_the_platform_calls_re_enters_itself_through_a_member() {
    let keys = Arc::new(Handlers::default());
    let _mock = RexcTest::mock(Keys(keys.clone()));
    let module = RexcTest::get();
    let seen = Arc::new(Mutex::new(Vec::<String>::new()));

    let log = seen.clone();
    let key = rexc::Closure::new(move |event: KeyEvent| {
        log.lock().unwrap().push(format!("key {}", event.code));
        if event.code > 0 {
            RexcTest::get().press_key(event.code - 1).unwrap_or(false)
        } else {
            true
        }
    });
    let log = seen.clone();
    let primitive = rexc::Closure::new(move |code: i32| {
        log.lock().unwrap().push(format!("primitive {code}"));
        if code > 0 {
            RexcTest::get().press_primitive(code - 1).map(|depth| depth + 1).unwrap_or(-1000)
        } else {
            0
        }
    });
    module.on_key(&key).unwrap();
    module.on_primitive(&primitive).unwrap();

    // The platform's own call, as Kotlin's key dispatch would make it.
    // Each handler is taken out in its own statement: `keys.key.lock().unwrap().clone().unwrap().call(..)` would keep
    // the guard (a temporary) for the whole statement, and the re-entering `press_key` would wait on it forever.
    let key_handler = keys.key.lock().unwrap().clone().unwrap();
    let primitive_handler = keys.primitive.lock().unwrap().clone().unwrap();
    let handled = key_handler.call((KeyEvent { code: 1, name: "key 1".into() },));
    let depth = primitive_handler.call((2,));
    assert_eq!(handled.unwrap(), true);
    assert_eq!(depth.unwrap(), 2);
    assert_eq!(seen.lock().unwrap().join(">"), "key 1>key 0>primitive 2>primitive 1>primitive 0");
}
