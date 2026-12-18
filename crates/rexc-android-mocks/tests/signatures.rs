//! What each module binds with, worked out by `rexc::Wire` from the compiled types, is what `rexc-decl` reads from the
//! declaration and the Kotlin Specs pin: the macro and the generator agree on every member's canonical text and shape.

use rexc_android_mocks::*;

#[test]
fn the_macro_and_the_generator_agree() {
    let mut declarations = rexc_decl::read_file(include_str!("../src/rexc.rs")).unwrap();
    declarations.extend(rexc_decl::read_file(include_str!("../../rexc-shared-types/src/types.rs")).unwrap());
    let compiled = [
        ("Clipboard", Clipboard::signatures()),
        ("Placements", Placements::signatures()),
        ("Adder", Adder::signatures()),
        ("RexcBuffers", RexcBuffers::signatures()),
        ("Changes", Changes::signatures()),
        ("RexcTest", RexcTest::signatures()),
        ("ActivityServices", ActivityServices::signatures()),
        ("Uptime", Uptime::signatures()),
        ("Reaches", Reaches::signatures()),
    ];
    let mut compared = 0;
    for (name, signatures) in compiled {
        let module = declarations.modules.iter().find(|m| m.name == name).unwrap();
        let find = |n: &str| declarations.find(n);
        for member in &module.members {
            if member.audience.unwrap_or(module.audience) == rexc_decl::Audience::Js {
                continue;
            }
            let wire_name = member.wire_name();
            let compiled = signatures.iter().find(|s| s.name == wire_name && s.kind != rexc::wire::Kind::Setter);
            let compiled = compiled.unwrap_or_else(|| panic!("{name}.{wire_name} has no signature"));
            assert_eq!(compiled.text, rexc_decl::canonical::member_text(member, &find), "{name}.{wire_name}");
            assert_eq!(
                compiled.shape.map(str::to_string),
                rexc_decl::transport::member(member),
                "{name}.{wire_name}"
            );
            compared += 1;
            if let Some(setter) =
                signatures.iter().find(|s| s.name == wire_name && s.kind == rexc::wire::Kind::Setter)
            {
                assert_eq!(setter.text, rexc_decl::canonical::setter_text(member, &find));
                assert_eq!(setter.shape.map(str::to_string), Some(rexc_decl::transport::setter(member)));
                compared += 1;
            }
        }
    }
    assert!(compared > 100, "{compared}");
}
