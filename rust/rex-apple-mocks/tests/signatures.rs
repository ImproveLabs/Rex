//! What each module binds with, worked out by `rex::Wire` from the compiled types, is what `rex-decl` reads from the
//! declaration and the Swift Specs pin.

use rex_apple_mocks::*;

#[test]
fn the_macro_and_the_generator_agree() {
    let declarations = rex_decl::read_file(include_str!("../src/declared.rs")).unwrap();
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
            let compiled = signatures.iter().find(|s| s.name == member.js_name && s.kind != rex::wire::Kind::Setter);
            let compiled = compiled.unwrap_or_else(|| panic!("{name}.{} has no signature", member.js_name));
            assert_eq!(compiled.text, rex_decl::canonical::member_text(member, &find), "{name}.{}", member.js_name);
            compared += 1;
        }
    }
    assert!(compared > 20, "{compared}");
    let find = |n: &str| declarations.find(n);
    let reach = rex_decl::canonical::type_text(&rex_decl::TypeRef::Named("Reach".into()), &find);
    assert_eq!(rex::wire::Text::of::<Reach>(), reach);
}
