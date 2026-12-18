//! A `@RexcModule` subclass of Expo's `Module` (`scripts/check-expo/fixture/Counter.swift`): Rexc creates it before any
//! app context, Expo's registry (with Rexc's patch, played by the stand-in core) registers that instance in each app
//! context, and JavaScript and Rust call and listen to the one object. Runs only against the Expo build.
#![cfg(rexc_expo)]
// Links the Swift library, where the Counter subclass and the check-expo stand-ins live.
use rexc_apple_fixture as _;
use rexc_apple_fixture_expo::Counter;
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::{Arc, Mutex};

extern "C" {
    fn rexc_check_expo_start() -> *mut c_void;
    fn rexc_check_expo_stop(host: *mut c_void);
    fn rexc_check_expo_call_module(
        host: *mut c_void,
        module: *const c_char,
        function: *const c_char,
        argument: *const c_char,
    ) -> *mut c_char;
    fn rexc_check_expo_listen_module(host: *mut c_void, module: *const c_char, event: *const c_char, listening: bool);
    fn rexc_check_expo_events(host: *mut c_void) -> *mut c_char;
    fn rexc_check_expo_counter_is_shared(host: *mut c_void) -> bool;
    fn rexc_check_expo_counter_creations() -> isize;
    fn rexc_check_free(pointer: *mut c_char);
}

struct Host(*mut c_void);

impl Host {
    fn start() -> Host {
        Host(unsafe { rexc_check_expo_start() })
    }
    fn take(pointer: *mut c_char) -> String {
        let text = unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned();
        unsafe { rexc_check_free(pointer) };
        text
    }
    fn call(&self, function: &str, argument: Option<&str>) -> String {
        let module = CString::new("Counter").unwrap();
        let function = CString::new(function).unwrap();
        let argument = argument.map(|a| CString::new(a).unwrap());
        let pointer = argument.as_ref().map_or(std::ptr::null(), |a| a.as_ptr());
        Host::take(unsafe { rexc_check_expo_call_module(self.0, module.as_ptr(), function.as_ptr(), pointer) })
    }
    fn listen(&self, listening: bool) {
        let module = CString::new("Counter").unwrap();
        let event = CString::new("changed").unwrap();
        unsafe { rexc_check_expo_listen_module(self.0, module.as_ptr(), event.as_ptr(), listening) }
    }
    fn events(&self) -> Vec<String> {
        Host::take(unsafe { rexc_check_expo_events(self.0) }).lines().map(str::to_string).collect()
    }
    fn is_shared(&self) -> bool {
        unsafe { rexc_check_expo_counter_is_shared(self.0) }
    }
    fn stop(self) {
        unsafe { rexc_check_expo_stop(self.0) }
    }
}

fn creations() -> isize {
    unsafe { rexc_check_expo_counter_creations() }
}

#[test]
fn a_module_subclass_is_one_instance_for_rust_and_every_app_context() {
    // Rexc creates the subclass before any app context exists (BaseModule.init(_detached:)), and Rust calls it.
    let counter = Counter::get();
    assert_eq!(creations(), 1);
    assert!(!counter.has_app_context().unwrap());
    assert_eq!(counter.increment(2).unwrap(), 2);

    let received = Arc::new(Mutex::new(Vec::new()));
    let sink = received.clone();

    // The first app context registers Rexc's instance and attaches itself to it.
    let first = Host::start();
    assert!(first.is_shared(), "Expo's registry holds Rexc's instance, with this app context");
    assert!(counter.has_app_context().unwrap());
    assert_eq!(creations(), 1);
    // JavaScript calls the same object: a @Rexc member and a @JS member.
    assert_eq!(first.call("value", None), "2.0");
    assert_eq!(first.call("javaScriptOnly", None), "'only JavaScript calls this'");

    // The combined listener count, in the four orders: the hooks run once when the listeners of both hosts together
    // start, and once when they stop.
    type Step = fn(&Host, &Counter, &mut Option<rexc::Subscription>, &Arc<Mutex<Vec<i64>>>);
    let rust_on: Step = |_, counter, subscription, sink| {
        let sink = sink.clone();
        *subscription = Some(counter.on_changed(move |value| sink.lock().unwrap().push(value.unwrap())).unwrap());
    };
    let rust_off: Step = |_, _, subscription, _| drop(subscription.take());
    let js_on: Step = |host, _, _, _| host.listen(true);
    let js_off: Step = |host, _, _, _| host.listen(false);
    for (name, steps) in [
        ("Rust, JS, Rust stops, JS stops", [rust_on, js_on, rust_off, js_off]),
        ("Rust, JS, JS stops, Rust stops", [rust_on, js_on, js_off, rust_off]),
        ("JS, Rust, Rust stops, JS stops", [js_on, rust_on, rust_off, js_off]),
        ("JS, Rust, JS stops, Rust stops", [js_on, rust_on, js_off, rust_off]),
    ] {
        counter.clear_hooks().unwrap();
        let mut subscription = None;
        for (index, step) in steps.iter().enumerate() {
            step(&first, &counter, &mut subscription, &sink);
            let expected: &[&str] = match index {
                0..=2 => &["start:changed"],
                _ => &["start:changed", "stop:changed"],
            };
            assert_eq!(counter.hooks().unwrap(), expected, "{name}, after step {}", index + 1);
        }
    }

    // An event of the subclass (BaseModule's dispatcher) reaches both hosts.
    let subscription = counter
        .on_changed({
            let sink = sink.clone();
            move |value| sink.lock().unwrap().push(value.unwrap())
        })
        .unwrap();
    first.listen(true);
    received.lock().unwrap().clear();
    assert_eq!(
        first.call("increment", Some("ignored")).starts_with("threw"),
        true,
        "JavaScript checks the argument type"
    );
    assert_eq!(counter.increment(3).unwrap(), 5);
    assert_eq!(*received.lock().unwrap(), [5]);
    assert!(first.events().iter().any(|e| e == "dispatch:changed:5"), "{:?}", first.events());

    // A second app context while the first lives: the same instance, now attached to the second.
    let second = Host::start();
    assert!(second.is_shared());
    assert_eq!(creations(), 1);
    assert_eq!(second.call("value", None), "5.0");

    // Reload: both app contexts go away; the instance and Rust's subscription stay, with its state.
    first.stop();
    second.stop();
    assert!(!counter.has_app_context().unwrap());
    assert_eq!(counter.increment(1).unwrap(), 6);
    assert_eq!(*received.lock().unwrap(), [5, 6]);
    let third = Host::start();
    assert!(third.is_shared());
    assert_eq!(third.call("value", None), "6.0");
    assert_eq!(creations(), 1);
    drop(subscription);
    third.stop();
}
