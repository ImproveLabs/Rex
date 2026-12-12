//! A one-time tool (REX.md 13, "Converting an existing module"): the Rust declaration of class-first modules, written
//! from the manifest their build already produces. Every member, property, event, record, enum and union the
//! manifest lists becomes a `#[rex::module]` trait member or a type with a Rex derive. It is not part of Rex's
//! surface, and goes with the class-first shape.

use crate::model::{self, Manifest, Ty};
use crate::{owned, parameter, pascal, rust_type_name, snake};
use rex_decl::names::{lower_camel, raw_value};
use std::collections::BTreeSet;
use std::fmt::Write as _;

/// The declarations of every module and type in `manifests` (Android's), skipping the types named in `skip`, which
/// the declaration imports instead (`uses`: one `use` line each).
pub fn convert(manifests: &[&str], skip: &[&str], uses: &[&str]) -> Result<String, String> {
    let manifests: Vec<Manifest> = manifests.iter().map(|m| model::read(m)).collect::<Result<_, _>>()?;
    let mut out = String::from("// Converted by rex-convert from the class-first manifests: edit it freely.\n\n");
    for line in uses {
        writeln!(out, "use {line};").unwrap();
    }
    if !uses.is_empty() {
        out.push('\n');
    }
    let mut seen = BTreeSet::new();
    for manifest in &manifests {
        // A record a union case of its name carries, and nothing else uses, is that case's values: the case declares them.
        let nested = |record: &str| inlined(manifest, record);
        for record in &manifest.records {
            let name = rust_type_name(&record.name);
            if nested(&record.name) {
                continue;
            }
            if skip.contains(&name.as_str()) || !seen.insert(name.clone()) {
                continue;
            }
            writeln!(out, "#[derive(Debug, Clone, PartialEq, rex::Record)]\npub struct {name} {{").unwrap();
            for field in &record.fields {
                writeln!(out, "    pub {}: {},", snake(&field.name), owned(&field.ty)?).unwrap();
            }
            out.push_str("}\n\n");
        }
        for enumeration in &manifest.enums {
            let name = rust_type_name(&enumeration.name);
            if skip.contains(&name.as_str()) || !seen.insert(name.clone()) {
                continue;
            }
            writeln!(out, "#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, rex::Enum)]\npub enum {name} {{").unwrap();
            for (_, raw) in &enumeration.cases {
                let variant = pascal(raw);
                if raw_value(&variant) != *raw {
                    return Err(format!("{name}: the raw value '{raw}' is not a variant's name in camel case"));
                }
                writeln!(out, "    {variant},").unwrap();
            }
            out.push_str("}\n\n");
        }
        for union in &manifest.unions {
            let name = rust_type_name(&union.name);
            if skip.contains(&name.as_str()) || !seen.insert(name.clone()) {
                continue;
            }
            writeln!(out, "#[derive(Debug, Clone, PartialEq, rex::Union)]\npub enum {name} {{").unwrap();
            for (member, ty) in &union.members {
                match ty {
                    Some(Ty::Record(record)) if nested(record) => {
                        let fields = &manifest
                            .records
                            .iter()
                            .find(|r| r.name == *record)
                            .ok_or("a nested record the manifest lacks")?
                            .fields;
                        let values: Vec<String> = fields
                            .iter()
                            .map(|f| Ok(format!("{}: {}", snake(&f.name), owned(&f.ty)?)))
                            .collect::<Result<_, String>>()?;
                        writeln!(out, "    {} {{ {} }},", pascal(member), values.join(", ")).unwrap()
                    }
                    Some(ty) => writeln!(out, "    {}({}),", pascal(member), owned(ty)?).unwrap(),
                    None => writeln!(out, "    {},", pascal(member)).unwrap(),
                }
            }
            out.push_str("}\n\n");
        }
    }
    let mut modules = BTreeSet::new();
    for manifest in &manifests {
        for module in &manifest.modules {
            if modules.insert(module.js_name.clone()) {
                write_module(&mut out, module, manifest.platform)?;
            }
        }
    }
    Ok(out)
}

fn name_attribute(rust: &str, js_name: &str) -> String {
    let bare = rust.trim_start_matches("r#");
    if lower_camel(bare) == js_name {
        String::new()
    } else {
        format!("name = \"{js_name}\"")
    }
}

fn rex_attribute(args: &[String]) -> String {
    let args: Vec<&String> = args.iter().filter(|a| !a.is_empty()).collect();
    if args.is_empty() {
        String::new()
    } else {
        format!("    #[rex({})]\n", args.iter().map(|a| a.as_str()).collect::<Vec<_>>().join(", "))
    }
}

fn write_module(out: &mut String, module: &model::Module, platform: model::Platform) -> Result<(), String> {
    let language = match platform {
        model::Platform::Android => "kotlin",
        model::Platform::Apple => "swift",
    };
    // `kotlin = "a.B"` for a platform object of a class other than `Any`.
    let class = |ty: &Ty| -> String {
        let ty = match ty {
            Ty::Optional(inner) => &**inner,
            ty => ty,
        };
        match ty {
            Ty::SharedRef(name) if !name.is_empty() && name != "kotlin.Any" && name != "AnyObject" => {
                format!("{language} = \"{name}\"")
            }
            _ => String::new(),
        }
    };
    let platform = match platform {
        model::Platform::Android => {
            format!("kotlin = \"{}\"", module.file.clone().unwrap_or_else(|| module.name.clone()))
        }
        model::Platform::Apple => format!("swift = \"{}\"", module.name),
    };
    writeln!(out, "#[rex::module({platform})]\npub trait {} {{", module.js_name).unwrap();
    for function in &module.functions {
        let name = snake(&function.js_name);
        let main_actor = if function.binding.isolation.as_deref() == Some("MainActor") {
            "main_actor".to_string()
        } else {
            String::new()
        };
        out.push_str(&rex_attribute(&[name_attribute(&name, &function.js_name), class(&function.returns), main_actor]));
        let mut parameters = vec!["&self".to_string()];
        for p in &function.parameters {
            let attribute = class(&p.ty);
            let attribute = if attribute.is_empty() { attribute } else { format!("#[rex({attribute})] ") };
            parameters.push(format!("{attribute}{}: {}", snake(&p.name), parameter(&p.ty)?));
        }
        let returns = match &function.returns {
            Ty::Unit => String::new(),
            ty => format!(" -> {}", owned(ty)?),
        };
        let asyncness = if function.is_async { "async " } else { "" };
        writeln!(out, "    {asyncness}fn {name}({}){returns};", parameters.join(", ")).unwrap();
    }
    for property in &module.properties {
        let name = snake(&property.js_name);
        let mut args = vec![if property.setter.is_some() { "get, set".to_string() } else { "get".to_string() }];
        args.push(name_attribute(&name, &property.js_name));
        args.push(class(&property.ty));
        out.push_str(&rex_attribute(&args));
        writeln!(out, "    fn {name}(&self) -> {};", owned(&property.ty)?).unwrap();
    }
    for event in &module.events {
        let name = snake(&event.js_name);
        out.push_str(&rex_attribute(&["event".to_string(), name_attribute(&name, &event.js_name)]));
        match &event.payload {
            Ty::Unit => writeln!(out, "    fn {name}();").unwrap(),
            ty => {
                let attribute = class(ty);
                let attribute = if attribute.is_empty() { attribute } else { format!("#[rex({attribute})] ") };
                writeln!(out, "    fn {name}({attribute}payload: {});", owned(ty)?).unwrap()
            }
        }
    }
    out.push_str("}\n\n");
    Ok(())
}

/// Whether `record` is carried by a union case of its own name and used nowhere else.
fn inlined(manifest: &Manifest, record: &str) -> bool {
    let carried = manifest.unions.iter().any(|u| {
        u.members
            .iter()
            .any(|(m, ty)| matches!(ty, Some(Ty::Record(r)) if r == record && pascal(m) == rust_type_name(r)))
    });
    if !carried {
        return false;
    }
    let mut uses = 0;
    let mut count = |ty: &Ty| uses += mentions(ty, record);
    for r in &manifest.records {
        r.fields.iter().for_each(|f| count(&f.ty));
    }
    for u in &manifest.unions {
        u.members.iter().filter_map(|(_, ty)| ty.as_ref()).for_each(&mut count);
    }
    for m in &manifest.modules {
        for f in &m.functions {
            f.parameters.iter().for_each(|p| count(&p.ty));
            count(&f.returns);
        }
        m.properties.iter().for_each(|p| count(&p.ty));
        m.events.iter().for_each(|e| count(&e.payload));
    }
    uses == 1
}

fn mentions(ty: &Ty, name: &str) -> usize {
    match ty {
        Ty::Record(n) | Ty::Enum(n) | Ty::Union(n) => usize::from(n == name),
        Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => mentions(inner, name),
        Ty::Function { parameters, result, .. } => {
            parameters.iter().map(|p| mentions(p, name)).sum::<usize>() + mentions(result, name)
        }
        _ => 0,
    }
}
