//! `generated/rexc.json` (REXC.md 6.7): the generator's model, written for tools such as the Node host's type
//! generator. Each module with its names, platforms and implementing classes; each member with its canonical text and
//! fingerprint (REXC.md 10.3); each declared type with its layout. Keys are written in alphabetical order whether or not
//! serde_json keeps insertion order, so the file is the same in every build; the header is the `generated` key, on
//! the file's second line.

use rexc_decl::canonical;
use rexc_decl::names::raw_value;
use rexc_decl::rust_module::rust_function_text;
use rexc_decl::{Audience, Member, MemberKind, ModuleDecl, Only, RustModuleDecl, RustType, TypeRef};

fn audience_json(audience: Audience) -> (Value, Value) {
    match audience {
        Audience::Both => (json!(false), json!(false)),
        Audience::Rs => (json!(true), json!(false)),
        Audience::Js => (json!(false), json!(true)),
    }
}
use serde_json::{json, Value};

use crate::project::RustExports;
use crate::rust_types::lower_camel;
use crate::spec::{self, Crate};
use crate::typescript::{reachable_types, shape, ts_type, type_names};
use crate::RustTypes;
use std::collections::BTreeSet;

/// The text of `rexc.json`.
pub fn file(krate: &Crate<'_>, header: &str, exports: &RustExports<'_>) -> Result<String, String> {
    let mut modules: Vec<Value> = krate.declarations.modules.iter().map(|m| module(krate, m)).collect();
    modules.extend(krate.declarations.rust_modules.iter().map(|m| rust_module(krate, m, exports)));
    let own_types = &krate.declarations.types;
    let mut pending = own_types.iter().map(|ty| ty.name().to_string()).collect();
    for member in krate.declarations.modules.iter().flat_map(|module| &module.members) {
        for parameter in &member.parameters {
            type_names(&parameter.ty, &mut pending);
        }
        type_names(&member.returns, &mut pending);
    }
    pending.extend(exports.reachable.iter().cloned());
    let reached = reachable_types(krate, pending);
    let external = reached.iter().filter(|name| krate.declarations.find(name).is_none());
    let types = own_types
        .iter()
        .chain(external.filter_map(|name| krate.find(name)))
        .map(|ty| declared_type(krate, ty, exports))
        .collect::<Result<Vec<_>, _>>()?;
    let mut root = json!({ "generated": header, "modules": modules, "package": krate.name, "types": types });
    let reached = |name: &&str| exports.lifetimes.reached.contains(name);
    if exports.lifetimes.objects.keys().any(reached) {
        root["objects"] = json!(exports
            .lifetimes
            .objects
            .iter()
            .filter(|(name, _)| reached(*name))
            .map(|(_, object)| object)
            .map(|object| json!({
                "name": object.name,
                "fingerprint": format!("{:016x}", rexc_decl::rust_module::rust_module_fingerprint(object)),
                "members": rust_members(&object.name, &object.functions, exports),
            }))
            .collect::<Vec<_>>());
    }
    if exports.lifetimes.listeners.keys().any(reached) {
        root["listeners"] = json!(exports
            .lifetimes
            .listeners
            .iter()
            .filter(|(name, _)| reached(*name))
            .map(|(_, listener)| listener)
            .map(|listener| json!({
                "name": listener.name,
                "fingerprint": format!("{:016x}", rexc_decl::rust_module::rust_listener_fingerprint(listener)),
                "members": rust_members(&listener.name, &listener.functions, exports),
            }))
            .collect::<Vec<_>>());
    }
    linked(krate, &mut root);
    let mut text = serde_json::to_string_pretty(&root).expect("a JSON value serializes");
    text.push('\n');
    Ok(text)
}

/// What the generated link crate calls (SERVICES.md 3.2): the crate's services, the providers it has, and its start
/// hooks, each with its platforms and file. A key is written only when its list has something, so the `rexc.json` of a
/// crate with none is what it was before services.
fn linked(krate: &Crate<'_>, root: &mut Value) {
    let declarations = krate.declarations;
    if !declarations.services.is_empty() {
        root["services"] = json!(declarations
            .services
            .iter()
            .map(|service| json!({
                "name": service.name,
                "optional": service.optional,
                "platforms": service.platforms.names(),
                "source": service.file,
            }))
            .collect::<Vec<_>>());
    }
    if !declarations.providers.is_empty() {
        root["providers"] = json!(declarations
            .providers
            .iter()
            .map(|provider| json!({
                "platforms": provider.platforms.names(),
                "service": format!("{}::{}", provider.service.krate.as_deref().unwrap_or("crate"), provider.service.name),
                "source": provider.file,
                "type": provider.ty,
            }))
            .collect::<Vec<_>>());
    }
    if !declarations.starts.is_empty() {
        root["starts"] = json!(declarations
            .starts
            .iter()
            .map(|start| json!({
                "host": start.host,
                "name": start.name,
                "platforms": start.platforms.names(),
                "source": start.file,
            }))
            .collect::<Vec<_>>());
    }
}

fn declared_type(krate: &Crate<'_>, ty: &RustType, exports: &RustExports<'_>) -> Result<Value, String> {
    let name = ty.name();
    let layout = canonical::type_text(&TypeRef::Named(name.to_string()), &|n| krate.find(n));
    Ok(match ty {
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
        RustType::Union { cases, .. } if exports.reachable.contains(name) => {
            let tag = krate.union_tag(name).expect("every scanned union has a tag");
            let find = |type_name: &str| krate.find(type_name);
            let cases = cases
                .iter()
                .map(|case| {
                    let fields = rexc_decl::tagged_case_fields(name, case, tag, &find)
                        .map_err(|error| error.in_file(krate.type_source(name)))?;
                    let fields: Vec<_> = fields
                        .iter()
                        .map(|(field, ty)| json!({ "name": lower_camel(field), "typescriptType": shape(ty, true) }))
                        .collect();
                    Ok(json!({ "fields": fields, "value": raw_value(&case.name) }))
                })
                .collect::<Result<Vec<_>, String>>()?;
            json!({ "cases": cases, "kind": "union", "layout": layout, "name": name, "tag": tag.name })
        }
        RustType::Union { .. } => json!({ "kind": "union", "layout": layout, "name": name }),
    })
}

fn rust_module(krate: &Crate<'_>, module: &RustModuleDecl, exports: &RustExports<'_>) -> Value {
    json!({
        "fingerprint": format!("{:016x}", exports.fingerprint(&module.name)),
        "implementation": "rust",
        "javascriptName": module.js_name,
        "kotlin": null,
        "members": rust_members(&module.name, &module.functions, exports),
        "name": module.name,
        "platforms": ["android"],
        "js": false,
        "rs": false,
        "source": krate.files.get(&module.name),
        "swift": null,
    })
}

fn rust_members(name: &str, functions: &[rexc_decl::RustFunction], exports: &RustExports<'_>) -> Vec<Value> {
    functions
        .iter()
        .map(|function| {
            let text = rust_function_text(function);
            let errors = exports.errors(name, &function.name);
            let error_codes: Vec<_> = errors
                .into_iter()
                .flat_map(|decl| &decl.variants)
                .map(|variant| {
                    let mut value = json!({ "code": variant.code, "message": variant.message });
                    if !variant.fields.is_empty() {
                        value["fields"] = json!(variant
                            .fields
                            .iter()
                            .map(|(name, ty)| {
                                json!({ "name": lower_camel(name), "typescriptType": shape(ty, true) })
                            })
                            .collect::<Vec<_>>());
                    }
                    value
                })
                .collect::<Vec<_>>();
            let parameters: Vec<_> = function
                .parameters
                .iter()
                .map(|parameter| {
                    json!({
                        "name": parameter.js_name,
                        "typescriptType": ts_type(&parameter.ty, &mut BTreeSet::new(), None),
                    })
                })
                .collect();
            json!({
                "arity": function.parameters.len(),
            "async": function.is_async,
                "errorCodes": error_codes,
                "errorType": errors.map(|decl| &decl.name),
                "fingerprint": canonical::fingerprint(&text),
                "javascriptName": function.js_name,
                "kind": if function.is_getter { "property" } else { "function" },
                "minArity": function.min_arity(),
                "name": function.name,
                "parameters": parameters,
                "platforms": ["android"],
                "js": false,
                "rs": false,
                "text": text,
                "typescriptReturnType": ts_type(&function.returns, &mut BTreeSet::new(), None),
            })
        })
        .collect()
}

fn platforms(android: bool, apple: bool, web: bool) -> Vec<&'static str> {
    [("android", android), ("apple", apple), ("web", web)]
        .into_iter()
        .filter(|(_, on)| *on)
        .map(|(p, _)| p)
        .collect()
}

fn module(krate: &Crate<'_>, module: &ModuleDecl) -> Value {
    let members: Vec<Value> = module.members.iter().map(|m| member(krate, module, m)).collect();
    let (rs, js) = audience_json(module.audience);
    json!({
        "javascriptName": module.js_name,
        "js": js,
        "kotlin": module.kotlin,
        "members": members,
        "name": module.name,
        "platforms": platforms(module.kotlin.is_some(), module.swift.is_some(), module.web.is_some()),
        "rs": rs,
        "source": krate.files.get(&module.name),
        "swift": module.swift,
        "web": module.web,
    })
}

fn member(krate: &Crate<'_>, module: &ModuleDecl, member: &Member) -> Value {
    let (pin, setter) = spec::pins(krate, member);
    let kind = match member.kind {
        MemberKind::Function => "function",
        MemberKind::Property { .. } => "property",
        MemberKind::Event { .. } => "event",
        MemberKind::Installed => "installed",
    };
    let android = module.kotlin.is_some() && member.only != Some(Only::Apple);
    let apple = module.swift.is_some() && member.only != Some(Only::Android);
    let web = module.web.is_some() && member.on_web() && member.kind != MemberKind::Installed;
    let (rs, js) = audience_json(member.audience_in(module));
    let mut out = vec![
        ("async", json!(member.is_async)),
        ("fingerprint", json!(pin.fingerprint)),
        ("javascriptName", json!(member.wire_name())),
        ("js", js),
        ("kind", json!(kind)),
        ("name", json!(member.name)),
        ("platforms", json!(platforms(android, apple, web))),
        ("rs", rs),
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
