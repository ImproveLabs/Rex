//! Every event of a module at once: a `<Module>Events` trait with one defaulted method per event, and
//! `<Module>::subscribe_all`, which subscribes an implementation to them all and returns one subscription.
const REX_TEST: &str = include_str!("../../../android/rex-test/manifest/rex-test.scan-exports.json");

#[test]
fn a_module_with_events_gets_an_events_trait_and_one_subscription_for_them_all() {
    let generated = rex_codegen::generate(&[REX_TEST]).unwrap();
    for expected in [
        "pub trait RexTestEvents: Send + Sync + 'static {\n    /// Event `tick`.\n    fn tick(&self, payload: Tick) {\n        let _ = payload;\n    }\n",
        "    fn failed(&self, event: &'static str, error: rex::Error) {\n",
        "    pub fn subscribe_all(&self, events: impl RexTestEvents) -> rex::Result<rex::Subscription> {\n",
        "                self.on_tick(move |payload| match payload {\n                    Ok(payload) => events.tick(payload),\n                    Err(error) => events.failed(\"tick\", error),\n                })?\n",
        "        Ok(rex::Subscription::from_fn(move || drop(subscriptions)))\n",
    ] {
        assert!(generated.contains(expected), "missing:\n{expected}\n---\n{generated}");
    }
    // A module without events has neither.
    assert!(!generated.contains("pub trait AdderEvents"), "{generated}");

    // A type already named `<Module>Events`, and an event named `failed`, move the generated names aside.
    let renamed = REX_TEST.replace("\"Tick\"", "\"RexTestEvents\"").replace("\"token\"", "\"failed\"");
    let generated = rex_codegen::generate(&[&renamed]).unwrap();
    assert!(generated.contains("pub trait RexTestEventHandlers: Send + Sync + 'static {"), "{generated}");
    assert!(generated.contains("    fn failed(&self, payload: rex::SharedRef) {"), "{generated}");
    assert!(generated.contains("    fn event_failed(&self, event: &'static str, error: rex::Error) {"), "{generated}");

    // A member named `subscribeAll` keeps its name: the method moves aside.
    let clashing = REX_TEST.replace("\"jsName\": \"add\"", "\"jsName\": \"subscribeAll\"");
    let generated = rex_codegen::generate(&[&clashing]).unwrap();
    assert!(generated.contains("pub fn subscribe_all_events(&self, events: impl RexTestEvents)"), "{generated}");
}
