use std::collections::BTreeSet;
use std::fmt::Write;

use rex_decl::names::{lower_camel, raw_value, upper_camel};
use rex_decl::rust_module::rust_module_fingerprint;
use rex_decl::{tagged_case_fields, RustModuleDecl, RustType, Shape, TypeRef, UnionCase};

use super::module_files::{doc, i64_shape, parameter_name, shape, ts_type, I64_NOTE};
use crate::project::RustExports;
use crate::spec::Crate;
use crate::RustTypes;

pub(crate) fn input_namespace(krate: &Crate<'_>, carried: &BTreeSet<String>) -> String {
    let mut name = "RexInputs".to_string();
    while carried.contains(&name) || krate.find(&name).is_some() {
        name.push('_');
    }
    name
}

pub(crate) fn module_file(
    krate: &Crate<'_>,
    module: &RustModuleDecl,
    exports: &RustExports<'_>,
    inputs: &str,
) -> String {
    let name = parameter_name(&module.name);
    let mut used = BTreeSet::new();
    let mut body = String::new();
    let mut codes = String::new();

    body.push_str(&doc("", module.doc.as_deref(), &[]));
    writeln!(body, "export type {name}Module = {{").unwrap();
    for function in &module.functions {
        let mut notes = Vec::new();
        for parameter in &function.parameters {
            if let Some(doc) = &parameter.doc {
                notes.push(format!("@param {} - {doc}", parameter_name(&parameter.js_name)));
            }
        }
        let has_i64 = |ty: &TypeRef| ty.any(&|t| matches!(t, TypeRef::Scalar("i64")));
        if function.parameters.iter().any(|p| has_i64(&p.ty)) || has_i64(&function.returns) {
            notes.push(I64_NOTE.to_string());
        }
        if let Some(errors) = exports.errors(&module.name, &function.name) {
            let alias = format!("{name}{}ErrorCode", upper_camel(&function.js_name));
            let values = errors.variants.iter().map(|variant| literal(&variant.code)).collect::<Vec<_>>();
            let union = if values.is_empty() { "never".to_string() } else { values.join(" | ") };
            writeln!(codes, "export type {alias} = {union};").unwrap();
            notes.push(format!("@throws An Error with a `{alias}` code."));
        }
        body.push_str(&doc("  ", function.doc.as_deref(), &notes));
        let parameters = function
            .parameters
            .iter()
            .enumerate()
            .map(|(index, parameter)| {
                let optional = if index >= function.min_arity() { "?" } else { "" };
                let ty = ts_type(&parameter.ty, &mut used, Some(inputs));
                format!("{}{optional}: {ty}", parameter_name(&parameter.js_name))
            })
            .collect::<Vec<_>>();
        let result = ts_type(&function.returns, &mut used, None);
        writeln!(body, "  {}({}): {result};", property(&function.js_name), parameters.join(", ")).unwrap();
    }
    body.push_str("};\n\n");
    if !codes.is_empty() {
        body.push_str(&codes);
        body.push('\n');
    }

    let registry = literal(&module.js_name);
    let fingerprint = format!("{:016x}", rust_module_fingerprint(module));
    let members = module.functions.iter().map(|f| literal(&f.js_name)).collect::<Vec<_>>().join(", ");
    writeln!(body, "const native = (globalThis as {{ expo?: {{ modules?: Record<string, Record<string, unknown>> }} }}).expo?.modules?.[{registry}];").unwrap();
    writeln!(body, "export const {name} = (native?.__rexFingerprint === \"{fingerprint}\"").unwrap();
    writeln!(body, "  ? native\n  : Object.fromEntries([{members}].map((member) => {{").unwrap();
    body.push_str("    const entry = native && Object.prototype.hasOwnProperty.call(native, member) ? native[member] : undefined;\n");
    body.push_str("    const missing = () => {\n");
    writeln!(
        body,
        "      throw Object.assign(new Error({} + member + {}), {{ code: \"ERR_REX_DRIFT\" }});",
        literal(&format!("Rust module {}.", module.js_name)),
        literal(" is missing from the installed app. Rebuild the app."),
    )
    .unwrap();
    body.push_str("    };\n    return [member, typeof entry === \"function\" ? entry.bind(native) : missing];\n");
    writeln!(body, "  }}))) as unknown as {name}Module;").unwrap();

    let mut out = format!("// {}\n", krate.module_header(&module.name));
    if !used.is_empty() {
        writeln!(out, "import type {{ {} }} from \"./types.gen\";", used.into_iter().collect::<Vec<_>>().join(", "))
            .unwrap();
    }
    out.push('\n');
    out.push_str(&body);
    out
}

pub(crate) fn input_types(
    out: &mut String,
    krate: &Crate<'_>,
    types: &RustTypes,
    inputs: &BTreeSet<String>,
    namespace: &str,
) -> Result<(), String> {
    if inputs.is_empty() {
        return Ok(());
    }
    let mut body = String::new();
    for ty in types.types.iter().filter(|ty| inputs.contains(ty.name())) {
        let name = ty.name();
        match ty {
            RustType::Record { fields, .. } => {
                writeln!(body, "export type {name} = {{").unwrap();
                for (field, ty) in fields {
                    let (optional, value) = field_type(ty, true, false);
                    writeln!(body, "  {}{optional}: {value};", property(&lower_camel(field))).unwrap();
                }
                body.push_str("};\n");
            }
            RustType::Enum { cases, .. } => {
                let values = cases.iter().map(|case| literal(&raw_value(case))).collect::<Vec<_>>();
                let union = if values.is_empty() { "never".to_string() } else { values.join(" | ") };
                writeln!(body, "export type {name} = {union};").unwrap();
            }
            RustType::Union { cases, .. } => tagged_union(&mut body, krate, types, name, cases, true)?,
        }
    }
    writeln!(out, "\nexport declare namespace {namespace} {{").unwrap();
    for line in body.lines() {
        writeln!(out, "  {line}").unwrap();
    }
    out.push_str("}\n");
    Ok(())
}

pub(crate) fn tagged_union(
    out: &mut String,
    krate: &Crate<'_>,
    types: &RustTypes,
    name: &str,
    cases: &[UnionCase],
    input: bool,
) -> Result<(), String> {
    if !input {
        out.push_str(&doc("", types.doc(name), &[]));
    }
    if cases.is_empty() {
        writeln!(out, "export type {name} = never;").unwrap();
        return Ok(());
    }
    let tag = krate.union_tag(name).expect("every scanned union has a tag");
    writeln!(out, "export type {name} =").unwrap();
    for (index, case) in cases.iter().enumerate() {
        let owner = format!("{name}::{}", case.name);
        let find = |n: &str| krate.find(n);
        let fields = tagged_case_fields(name, case, tag, &find).map_err(|e| e.in_file(krate.type_source(name)))?;
        let end = if index + 1 == cases.len() { ";" } else { "" };
        if !input {
            out.push_str(&doc("  ", types.doc(&owner), &[]));
        }
        let discriminant = format!("{}: {}", property(&tag.name), literal(&raw_value(&case.name)));
        if fields.is_empty() {
            writeln!(out, "  | {{ {discriminant} }}{end}").unwrap();
            continue;
        }
        writeln!(out, "  | {{\n      {discriminant};").unwrap();
        for (field, ty) in fields {
            if !input {
                let notes = if i64_shape(ty) { vec![I64_NOTE.to_string()] } else { vec![] };
                let field_owner = match case.values.as_slice() {
                    [(_, Shape::Named(record))] if case.style == rex_decl::CaseStyle::Tuple => record.as_str(),
                    _ => &owner,
                };
                out.push_str(&doc("      ", types.doc(&format!("{field_owner}.{field}")), &notes));
            }
            let (optional, value) = field_type(ty, input, true);
            writeln!(out, "      {}{optional}: {value};", property(&lower_camel(field))).unwrap();
        }
        writeln!(out, "    }}{end}").unwrap();
    }
    Ok(())
}

fn field_type(ty: &Shape, input: bool, in_union: bool) -> (&'static str, String) {
    let value = shape(ty, in_union);
    if input && matches!(ty, Shape::Optional(_)) {
        ("?", format!("{value} | undefined"))
    } else {
        ("", value)
    }
}

fn property(name: &str) -> String {
    if !name.is_empty()
        && name
            .chars()
            .enumerate()
            .all(|(i, c)| c == '$' || c == '_' || c.is_ascii_alphabetic() || i > 0 && c.is_ascii_digit())
    {
        name.to_string()
    } else {
        literal(name)
    }
}

fn literal(text: &str) -> String {
    serde_json::to_string(text).expect("a string serializes")
}
