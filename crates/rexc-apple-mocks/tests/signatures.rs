//! What each module binds with, worked out by `rexc::Wire` from the compiled types, is what `rexc-decl` reads from the
//! declaration and the Swift Specs pin.

use rexc_apple_mocks::*;

#[test]
fn the_macro_and_the_generator_agree() {
    let declarations = rexc_decl::read_file(include_str!("../src/rexc.rs")).unwrap();
    let compiled = [
        ("Handles", Handles::signatures()),
        ("MainThread", MainThread::signatures()),
        ("Shapes", Shapes::signatures()),
    ];
    let mut compared = 0;
    for (name, signatures) in compiled {
        let module = declarations.modules.iter().find(|m| m.name == name).unwrap();
        let find = |n: &str| declarations.find(n);
        for member in &module.members {
            let wire_name = member.wire_name();
            let compiled = signatures.iter().find(|s| s.name == wire_name && s.kind != rexc::wire::Kind::Setter);
            let compiled = compiled.unwrap_or_else(|| panic!("{name}.{wire_name} has no signature"));
            assert_eq!(compiled.text, rexc_decl::canonical::member_text(member, &find), "{name}.{wire_name}");
            compared += 1;
        }
    }
    assert!(compared > 20, "{compared}");
    let find = |n: &str| declarations.find(n);
    let reach = rexc_decl::canonical::type_text(&rexc_decl::TypeRef::Named("Reach".into()), &find);
    assert_eq!(rexc::wire::Text::of::<Reach>(), reach);
}
