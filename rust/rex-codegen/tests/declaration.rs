//! A module declared in Rust generates the Rust a manifest of the same module generates, binding with what the
//! compiler plugin stamped for the Kotlin module.

use rex_codegen::{declaration, generate_items, Declared, RustTypes};

const SHARED_TYPES: &str = include_str!("../../rex-shared-types/src/types.rs");

fn generate(source: &str, types: &RustTypes) -> String {
    let file = syn::parse_file(source).unwrap();
    let syn::Item::Trait(item) = &file.items[0] else { panic!("a trait") };
    let module = rex_declare::read_module(item).unwrap();
    let args = vec![("name".to_string(), Some(module.name.clone()))];
    let manifest = declaration::android(&module, &args, types).unwrap();
    let declared = Declared { path: "crate::types", types };
    generate_items(&[manifest], Some(&declared)).unwrap()
}

#[test]
fn a_declared_module_binds_as_the_plugin_stamped_it() {
    let types = RustTypes::parse("").unwrap();
    let generated = generate("trait Adder { fn add(&self, a: i32, b: i32) -> i32; }", &types);
    // `AdderModule.add` in android/rex-test, as its manifest lists it.
    assert!(
        generated.contains(r#"module.bind(rex::android::Kind::Function, "add", "(II)I#52b26b5978e441b0")?"#),
        "{generated}"
    );
    assert!(generated.contains("pub fn add(&self, a: i32, b: i32) -> rex::Result<i32>"), "{generated}");
    assert!(generated.contains("pub trait AdderMock"), "{generated}");
    assert!(!generated.contains("bind_all"), "{generated}");
}

#[test]
fn declared_types_and_events_bind_as_the_plugin_stamped_them() {
    let types = RustTypes::parse(SHARED_TYPES).unwrap();
    let generated = generate(
        "trait Placements {
            fn nudge(&self, placement: &Placement, by: f64) -> Placement;
            #[event]
            fn placed(&self, placement: Placement);
        }",
        &types,
    );
    // `PlacementsModule` in android/rex-test-extra, as its manifest lists it.
    assert!(generated.contains("\"(bD)b#"), "{generated}");
    assert!(
        generated.contains("use crate::types::{Placement, Anchor};") || generated.contains("use crate::types::"),
        "{generated}"
    );
    assert!(generated.contains("placed"), "{generated}");
}
