//! A member whose Rust name is one the generated API already takes fails generation with a message naming the name,
//! on every backend alike, instead of generating a second definition (E0592) on one backend only. The names a module
//! always has (`get`, `try_get`, `bind`, `bind_as`, `raw`, `mock`) are reserved everywhere, so a module that generates
//! for one backend, or for its mock (`rust/rex-android-mocks`, `rust/rex-apple-mocks`, which run this generation),
//! generates for all. Names a member only might take give way instead: `subscribe_all` becomes
//! `subscribe_all_events` and `emit_<event>` becomes `emit_<event>_event`, and a clash between two derived names fails.

const ANDROID: &str = include_str!("../../../android/rex-test/manifest/rex-test.scan-exports.json");
const APPLE: &str = include_str!("../../rex-apple-mocks/swift.rex.json");

/// The manifest with each `(module, kind, from, to)` member renamed (its JavaScript name, which its Rust name follows).
fn renamed(manifest: &str, renames: &[(&str, &str, &str, &str)]) -> String {
    let mut json: serde_json::Value = serde_json::from_str(manifest).unwrap();
    for (module, kind, from, to) in renames {
        let modules = json["exports"]["modules"].as_array_mut().unwrap();
        let module = modules.iter_mut().find(|m| m["jsName"] == *module).unwrap_or_else(|| panic!("no {module}"));
        let members = module[*kind].as_array_mut().unwrap_or_else(|| panic!("no {kind}"));
        let member = members.iter_mut().find(|m| m["jsName"] == *from).unwrap_or_else(|| panic!("no {from}"));
        member["jsName"] = serde_json::Value::from(*to);
    }
    serde_json::to_string(&json).unwrap()
}

fn refused(manifest: &str, renames: &[(&str, &str, &str, &str)]) -> String {
    match rex_codegen::generate(&[&renamed(manifest, renames)]) {
        Ok(_) => panic!("{renames:?} generated"),
        Err(error) => error,
    }
}

const RESERVED: [(&str, &str); 6] =
    [("get", "get"), ("tryGet", "try_get"), ("bind", "bind"), ("bindAs", "bind_as"), ("raw", "raw"), ("mock", "mock")];

#[test]
fn a_kotlin_member_with_a_reserved_name_fails_naming_it() {
    for (js, rust) in RESERVED {
        let error = refused(ANDROID, &[("Adder", "functions", "add", js)]);
        assert!(
            error.starts_with(&format!(
                "Adder: member `{js}` would be `Adder::{rust}` in Rust, which every module's generated API has ("
            )),
            "{error}"
        );
        assert!(
            error.ends_with("Rename the member: these names are reserved on every backend and under mocks: get, try_get, bind, bind_as, raw, mock"),
            "{error}"
        );
    }
}

#[test]
fn a_swift_member_with_a_reserved_name_fails_with_the_same_message() {
    for (js, rust) in RESERVED {
        let apple = refused(APPLE, &[("Shapes", "functions", "describe", js)]);
        let android = refused(ANDROID, &[("Adder", "functions", "add", js)]);
        assert!(apple.starts_with(&format!("Shapes: member `{js}` would be `Shapes::{rust}` in Rust")), "{apple}");
        // The same words, whichever platform declares the module.
        assert_eq!(apple.replace("Shapes", "M"), android.replace("Adder", "M"));
    }
    // A property takes its name as a function does.
    let error = refused(APPLE, &[("Handles", "properties", "current", "raw")]);
    assert!(error.starts_with("Handles: property `raw` would be `Handles::raw` in Rust"), "{error}");
}

#[test]
fn a_property_and_a_function_of_one_javascript_name_fail() {
    let error = refused(APPLE, &[("Handles", "functions", "tokenName", "current")]);
    assert_eq!(
        error,
        "Handles: property `current` and member `current` would both be `Handles::current` in Rust: rename one"
    );
}

#[test]
fn a_member_named_as_a_derived_method_fails() {
    // A property's setter.
    let error = refused(ANDROID, &[("Changes", "functions", "seen", "setLast")]);
    assert_eq!(
        error,
        "Changes: the setter of property `last` and member `setLast` would both be `Changes::set_last` in Rust: rename one"
    );
    // A sync `@MainActor` member's in-place form.
    let error = refused(APPLE, &[("MainThread", "functions", "releaseCooperativePool", "peekTitleNow")]);
    assert_eq!(
        error,
        "MainThread: member `peekTitleNow` and the in-place form of `@MainActor` member `peekTitle` would both be `MainThread::peek_title_now` in Rust: rename one"
    );
    // An event's subscription.
    let error = refused(APPLE, &[("Shapes", "functions", "describe", "onDrawn")]);
    assert_eq!(
        error,
        "Shapes: the subscription to event `drawn` and member `onDrawn` would both be `Shapes::on_drawn` in Rust: rename one"
    );
}

#[test]
fn subscribe_all_and_an_emitter_give_way_to_a_member_and_fail_only_when_both_names_are_taken() {
    // One member each: the generated method takes the other name.
    let generated = rex_codegen::generate(&[&renamed(
        APPLE,
        &[("Shapes", "functions", "describe", "subscribeAll"), ("Shapes", "functions", "announce", "emitDrawn")],
    )])
    .unwrap();
    assert!(generated.contains("    pub fn subscribe_all_events(&self, events: impl ShapesEvents)"));
    assert!(generated.contains("    pub fn emit_drawn_event(&self, payload: Shape)"));
    // A member is named after each, too.
    let error = refused(
        APPLE,
        &[("Shapes", "functions", "describe", "subscribeAll"), ("Shapes", "functions", "all", "subscribeAllEvents")],
    );
    assert_eq!(
        error,
        "Shapes: the subscription to every event and member `subscribeAllEvents` would both be `Shapes::subscribe_all_events` in Rust: rename one"
    );
    let error = refused(
        APPLE,
        &[("Shapes", "functions", "describe", "emitDrawn"), ("Shapes", "functions", "all", "emitDrawnEvent")],
    );
    assert_eq!(
        error,
        "Shapes: the mock's sender of event `drawn` and member `emitDrawnEvent` would both be `Shapes::emit_drawn_event` in Rust: rename one"
    );
}

#[test]
fn a_member_may_share_a_name_with_an_events_trait_method() {
    // `ShapesEvents::drawn` is the trait's, `Shapes::drawn` the module's: they don't meet.
    let generated = rex_codegen::generate(&[&renamed(APPLE, &[("Shapes", "functions", "describe", "drawn")])]).unwrap();
    assert!(generated.contains("    fn drawn(&self, payload: Shape) {"));
    assert!(generated.contains("    pub fn drawn(&self, shape: &Shape) -> rex::Result<String> {"));
}

#[test]
fn the_kotlin_mock_has_the_same_names() {
    // The mock trait's methods are the module's members, so a name the module refuses is not left to the mock.
    let error = refused(ANDROID, &[("Changes", "functions", "seen", "mock")]);
    assert!(error.starts_with("Changes: member `mock` would be `Changes::mock` in Rust"), "{error}");
}
