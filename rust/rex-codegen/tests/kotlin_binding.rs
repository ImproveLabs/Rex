//! The Android binding worked out from declared types agrees with the one the compiler plugin stamped, member for
//! member, on Rex's own test modules: from the plugin's description of the Kotlin types, and from the Rust
//! declarations the Kotlin types were generated from.

use rex_codegen::kotlin_binding::{self, KotlinBinding};
use rex_codegen::model::{self, Manifest, Ty};
use rex_codegen::RustTypes;

const MANIFEST: &str = include_str!("../../../android/rex-test/manifest/rex-test.scan-exports.json");
const SHARED_TYPES: &str = include_str!("../../rex-shared-types/src/types.rs");

/// Each member the plugin stamped, with what this works out for it from `types`; skips the shapes a declaration
/// can't spell (primitive arrays, `Promise` lambdas).
fn compare(plugin: &Manifest, types: &Manifest, only: impl Fn(&[&Ty]) -> bool) -> usize {
    let mut compared = 0;
    for module in &plugin.modules {
        for function in &module.functions {
            let shape = function.binding.shape.as_deref().unwrap_or("");
            if shape.contains(['N', 'G', 'R', 'U', 'O']) || shape.is_empty() {
                continue;
            }
            let mut tys: Vec<&Ty> = function.parameters.iter().map(|p| &p.ty).collect();
            tys.push(&function.returns);
            if !only(&tys) {
                continue;
            }
            let parameters: Vec<Ty> = function.parameters.iter().map(|p| p.ty.clone()).collect();
            let worked_out = kotlin_binding::function(&parameters, &function.returns, function.is_async, types)
                .unwrap_or_else(|e| panic!("{}.{}: {e}", module.name, function.name));
            let KotlinBinding { shape: ours, fingerprint, signature } = worked_out;
            assert_eq!(
                (ours.as_str(), fingerprint.as_str()),
                (shape, function.binding.fingerprint.as_deref().unwrap()),
                "{}.{}: {signature}",
                module.name,
                function.name
            );
            compared += 1;
        }
        for event in &module.events {
            if !only(&[&event.payload]) {
                continue;
            }
            let ours = kotlin_binding::event(&event.payload, types);
            assert_eq!(
                ours.fingerprint,
                event.binding.fingerprint.clone().unwrap(),
                "{}.{} event",
                module.name,
                event.name
            );
            compared += 1;
        }
    }
    compared
}

fn mentions_promise_lambda(ty: &Ty) -> bool {
    match ty {
        Ty::Function { .. } => true,
        Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => mentions_promise_lambda(inner),
        _ => false,
    }
}

#[test]
fn every_member_the_plugin_stamped_binds_alike() {
    let plugin = model::read(MANIFEST).unwrap();
    // Closures are compared too, except that `fn(Int)->Promise<Int>` reads like a suspend lambda in the model.
    let compared = compare(&plugin, &plugin, |tys| {
        !tys.iter().any(|ty| matches!(ty, Ty::Function { is_async: true, .. }) && mentions_promise_lambda(ty))
    });
    eprintln!("plugin: {compared}");
    assert!(compared >= 60, "compared only {compared}");
}

#[test]
fn members_taking_rust_declared_types_bind_alike_from_the_declarations() {
    let plugin = model::read(MANIFEST).unwrap();
    let declared = RustTypes::parse(SHARED_TYPES).unwrap().kotlin_manifest();
    let names: Vec<String> =
        declared.records.iter().map(|r| r.name.clone()).chain(declared.unions.iter().map(|u| u.name.clone())).collect();
    fn only_declared(ty: &Ty, names: &[String]) -> bool {
        match ty {
            Ty::Record(name) | Ty::Union(name) | Ty::Enum(name) => names.contains(name),
            Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => only_declared(inner, names),
            Ty::Function { parameters, result, .. } => {
                parameters.iter().all(|p| only_declared(p, names)) && only_declared(result, names)
            }
            _ => true,
        }
    }
    let uses_declared = |ty: &Ty| -> bool {
        match ty {
            Ty::Record(_) | Ty::Union(_) => true,
            Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => matches!(**inner, Ty::Record(_) | Ty::Union(_)),
            _ => false,
        }
    };
    let compared = compare(&plugin, &declared, |tys| {
        tys.iter().all(|ty| only_declared(ty, &names)) && tys.iter().any(|ty| uses_declared(ty))
    });
    eprintln!("declared: {compared}");
    assert!(compared >= 3, "compared only {compared}");
}
