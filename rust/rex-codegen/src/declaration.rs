//! A module declared in Rust (`rex-declare`'s [`ModuleDecl`]), lowered to the manifest model, so the one generator
//! that writes a manifest's Rust writes its Rust too. Android's bindings come from the declared types
//! ([`crate::kotlin_binding`]), not from a compiled module.
//!
//! What the surface spells is kept in the constants below, so a change of spelling changes one place.

use crate::kotlin_binding;
use crate::model::{Binding, Event, Function, Manifest, Module, Parameter, Platform, Ty};
use crate::RustTypes;
use rex_declare::{Diagnostic, ModuleDecl, TypeRef};

/// The member attribute that makes a method an event: Kotlin emits it, Rust subscribes.
pub const EVENT: &str = "event";
/// The module attribute's argument naming the module as JavaScript and the registry know it.
pub const NAME: &str = "name";

/// The module as Android's manifest would describe it, with the declared types in Kotlin's names.
pub fn android(
    module: &ModuleDecl,
    args: &[(String, Option<String>)],
    types: &RustTypes,
) -> rex_declare::Result<Manifest> {
    let mut manifest = types.kotlin_manifest();
    let find = |name: &str| types.types.iter().find(|t| t.name() == name).cloned();
    let resolve = |ty: &TypeRef, span| rex_declare::resolve_with(ty, span, &find);
    let js_name = args
        .iter()
        .find(|(key, _)| key == NAME)
        .and_then(|(_, value)| value.clone())
        .unwrap_or_else(|| module.name.clone());
    let mut functions = Vec::new();
    let mut events = Vec::new();
    for member in &module.members {
        let camel = crate::lower_camel(&member.name);
        if member.attrs.iter().any(|a| a.name == EVENT) {
            if member.is_async || member.returns != TypeRef::Unit {
                return Err(Diagnostic::new(member.span, format!("the event `{}` returns nothing and is not async: Kotlin emits it, and every subscriber hears it", member.name)));
            }
            let payload = match &member.parameters[..] {
                [] => Ty::Unit,
                [one] => resolve(&one.ty, one.span)?,
                [_, second, ..] => {
                    return Err(Diagnostic::new(
                        second.span,
                        format!("the event `{}` carries one value: carry a record of them", member.name),
                    ))
                }
            };
            let binding = kotlin_binding::event(&payload, &manifest);
            events.push(Event {
                name: format!("on{}", pascal(&camel)),
                js_name: camel,
                payload,
                binding: Binding { fingerprint: Some(binding.fingerprint), ..Binding::default() },
            });
            continue;
        }
        let parameters = member
            .parameters
            .iter()
            .map(|p| Ok(Parameter { name: crate::lower_camel(&p.name), ty: resolve(&p.ty, p.span)? }))
            .collect::<rex_declare::Result<Vec<_>>>()?;
        let returns = resolve(&member.returns, member.span)?;
        let tys: Vec<Ty> = parameters.iter().map(|p| p.ty.clone()).collect();
        let binding = kotlin_binding::function(&tys, &returns, member.is_async, &manifest)
            .map_err(|e| Diagnostic::new(member.span, format!("`{}`: {e}", member.name)))?;
        functions.push(Function {
            name: camel.clone(),
            js_name: camel,
            is_async: member.is_async,
            parameters,
            returns,
            binding: Binding {
                shape: Some(binding.shape),
                fingerprint: Some(binding.fingerprint),
                ..Binding::default()
            },
        });
    }
    manifest.platform = Platform::Android;
    manifest.modules.push(Module {
        name: module.name.clone(),
        js_name,
        file: None,
        functions,
        properties: Vec::new(),
        events,
        java_script_only: Vec::new(),
        apple: None,
    });
    Ok(manifest)
}

fn pascal(camel: &str) -> String {
    let mut chars = camel.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().chain(chars).collect(),
        None => String::new(),
    }
}
