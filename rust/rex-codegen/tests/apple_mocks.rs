//! The mock of a Swift module sends each event with `emit_<event>`, or `emit_<event>_event` when the module has a
//! member of that name: the rule a Kotlin module's mock follows (`kotlin_mocks.rs`).

const INVENTORY: &str = include_str!("fixtures/apple/inventory.scan-exports.json");

#[test]
fn a_swift_mock_emitter_steps_aside_for_a_member_of_its_name() {
    let plain = rex_codegen::generate(&[INVENTORY]).unwrap();
    assert!(plain.contains("            pub fn emit_changed(&self, payload: Change) {\n"), "{plain}");

    // A member `emitChanged` beside the event `changed`.
    let renamed = INVENTORY
        .replace("\"name\": \"echo\"", "\"name\": \"emitChanged\"")
        .replace("\"jsName\": \"echo\"", "\"jsName\": \"emitChanged\"");
    assert_ne!(renamed, INVENTORY, "the fixture's `echo` member moved");
    let generated = rex_codegen::generate(&[&renamed]).unwrap();
    assert!(generated.contains("pub fn emit_changed(&self, stock: &Stock) -> rex::Result<Stock>"), "{generated}");
    assert!(generated.contains("            pub fn emit_changed_event(&self, payload: Change) {\n"), "{generated}");
}
