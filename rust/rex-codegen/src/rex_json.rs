//! `generated/rex.json` (REX.md 6.7): the generator's model, written for tools such as the Node host's type
//! generator. Each module with its names, platforms and implementing classes; each member with its canonical text and
//! fingerprint (REX.md 10.3); each declared type with its layout. Keys are written in alphabetical order whether or not
//! serde_json keeps insertion order, so the file is the same in every build; the header is the `generated` key, on
//! the file's second line.

use rex_decl::canonical;
use rex_decl::names::raw_value;
use rex_decl::{Member, MemberKind, ModuleDecl, Only, RustType, TypeRef};
use serde_json::{json, Value};

use crate::rust_types::lower_camel;
use crate::spec::{self, Crate};
use crate::typescript::{reachable_types, type_names};
use crate::RustTypes;

/// The text of `rex.json`.
pub fn file(krate: &Crate<'_>, header: &str) -> String {
    let modules: Vec<Value> = krate.declarations.modules.iter().map(|m| module(krate, m)).collect();
    let own_types = &krate.declarations.types;
    let mut pending = own_types.iter().map(|ty| ty.name().to_string()).collect();
    for member in krate.declarations.modules.iter().flat_map(|module| &module.members) {
        for parameter in &member.parameters {
            type_names(&parameter.ty, &mut pending);
        }
        type_names(&member.returns, &mut pending);
    }
    let reached = reachable_types(krate, pending);
    let external = reached.iter().filter(|name| krate.declarations.find(name).is_none());
    let types: Vec<Value> = own_types
        .iter()
        .chain(external.filter_map(|name| krate.find(name)))
        .map(|ty| declared_type(krate, ty))
        .collect();
    let root = json!({ "generated": header, "modules": modules, "package": krate.name, "types": types });
    let mut text = serde_json::to_string_pretty(&root).expect("a JSON value serializes");
    text.push('\n');
    text
}

fn declared_type(krate: &Crate<'_>, ty: &RustType) -> Value {
    let name = ty.name();
    let layout = canonical::type_text(&TypeRef::Named(name.to_string()), &|n| krate.find(n));
    match ty {
        RustType::Record { fields, .. } => {
            let fields: Vec<_> = fields
                .iter()
                .map(|(name, shape)| json!({ "name": lower_camel(name), "swiftType": RustTypes::swift_type(shape) }))
                .collect();
            json!({ "fields": fields, "kind": "record", "layout": layout, "name": name })
        }
        RustType::Enum { cases, .. } => {
            let values: Vec<_> = cases.iter().map(|case| raw_value(case)).collect();
            json!({ "kind": "enum", "layout": layout, "name": name, "values": values })
        }
        RustType::Union { .. } => json!({ "kind": "union", "layout": layout, "name": name }),
    }
}

fn platforms(android: bool, apple: bool) -> Vec<&'static str> {
    [("android", android), ("apple", apple)].into_iter().filter(|(_, on)| *on).map(|(p, _)| p).collect()
}

fn module(krate: &Crate<'_>, module: &ModuleDecl) -> Value {
    let members: Vec<Value> = module.members.iter().map(|m| member(krate, module, m)).collect();
    json!({
        "javascriptName": module.js_name,
        "kotlin": module.kotlin,
        "members": members,
        "name": module.name,
        "platforms": platforms(module.kotlin.is_some(), module.swift.is_some()),
        "rustOnly": module.rust_only,
        "source": krate.files.get(&module.name),
        "swift": module.swift,
    })
}

fn member(krate: &Crate<'_>, module: &ModuleDecl, member: &Member) -> Value {
    let (pin, setter) = spec::pins(krate, member);
    let kind = match member.kind {
        MemberKind::Function => "function",
        MemberKind::Property { .. } => "property",
        MemberKind::Event { .. } => "event",
    };
    let android = module.kotlin.is_some() && member.only != Some(Only::Apple);
    let apple = module.swift.is_some() && member.only != Some(Only::Android);
    let mut out = vec![
        ("async", json!(member.is_async)),
        ("fingerprint", json!(pin.fingerprint)),
        ("javascriptName", json!(member.js_name)),
        ("kind", json!(kind)),
        ("name", json!(member.name)),
        ("platforms", json!(platforms(android, apple))),
        ("rustOnly", json!(member.rust_only || module.rust_only)),
        ("text", json!(pin.text)),
    ];
    if apple {
        let parameters: Vec<_> = member.parameters.iter().map(|parameter| {
            json!({ "name": parameter.js_name, "swiftType": spec::swift_type(&parameter.ty, &parameter.classes) })
        }).collect();
        out.push(("parameters", json!(parameters)));
        out.push(("swiftReturnType", json!(spec::swift_type(&member.returns, &member.classes))));
    }
    if let Some(setter) = setter {
        out.push(("setter", json!({ "fingerprint": setter.fingerprint, "text": setter.text })));
    }
    out.sort_by_key(|(key, _)| *key);
    Value::Object(out.into_iter().map(|(k, v)| (k.to_string(), v)).collect())
}
