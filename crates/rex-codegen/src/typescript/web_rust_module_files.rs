//! `<RustModule>.gen.web.ts`: wasm binary calls into pure-Rust modules (`REX_WEB`).

use super::module_files::{doc, parameter_name, ts_type, I64_NOTE};
use super::web_codec;
use crate::project::RustExports;
use crate::spec::Crate;
use rex_decl::{RustFunction, RustModuleDecl, TypeRef};
use std::collections::BTreeSet;
use std::fmt::Write;

pub fn files(
    krate: &Crate<'_>,
    header: &str,
    modules: &[&RustModuleDecl],
    _exports: &RustExports<'_>,
    inputs: &str,
) -> Result<std::collections::BTreeMap<String, String>, String> {
    let mut out = std::collections::BTreeMap::new();
    for module in modules {
        out.insert(
            format!("{}.gen.web.ts", module.name),
            module_file(krate, header, module, inputs)?,
        );
    }
    Ok(out)
}

fn module_file(krate: &Crate<'_>, header: &str, module: &RustModuleDecl, inputs: &str) -> Result<String, String> {
    let name = parameter_name(&module.name);
    let mut used = BTreeSet::new();
    let mut body = String::new();
    let registry = encode_string(&module.js_name);

    writeln!(
        body,
        "import {{ rexWebInvoke }} from \"@improvelabs/rex/web\";\nimport {{ Reader, Writer }} from \"@improvelabs/rex/web\";"
    )
    .unwrap();
    writeln!(
        body,
        "import type {{ {name}Module }} from \"./{name}.gen\";\n"
    )
    .unwrap();
    for object in object_deps(krate, module) {
        writeln!(
            body,
            "import {{ encode{object}, decode{object} }} from \"./{object}.gen.web.ts\";"
        )
        .unwrap();
    }

    body.push_str(&doc(
        "",
        Some(&format!("Web runtime for Rust module `{name}` (wasm).")),
        &[],
    ));
    writeln!(body, "export const {name}: {name}Module = {{").unwrap();

    for function in &module.functions {
        if function.is_async || !web_supported(krate, function) {
            continue;
        }
        body.push_str(&web_function(krate, function, &registry, &mut used, inputs)?);
    }

    body.push_str("};\n");
    let mut out = format!("// {header}\n");
    if !used.is_empty() {
        writeln!(
            out,
            "import type {{ {} }} from \"./types.gen\";",
            used.into_iter().collect::<Vec<_>>().join(", ")
        )
        .unwrap();
        out.push('\n');
    }
    out.push_str(&body);
    Ok(out)
}

fn object_deps(krate: &Crate<'_>, module: &RustModuleDecl) -> BTreeSet<String> {
    let mut names = BTreeSet::new();
    for function in &module.functions {
        collect_object_types(krate, &function.returns, &mut names);
        for parameter in &function.parameters {
            collect_object_types(krate, &parameter.ty, &mut names);
        }
    }
    names
}

fn collect_object_types(krate: &Crate<'_>, ty: &TypeRef, out: &mut BTreeSet<String>) {
    match ty {
        TypeRef::Named(name) if krate.is_object(name) => {
            out.insert(name.clone());
        }
        TypeRef::Optional(inner) | TypeRef::List(inner) | TypeRef::Map(inner) => {
            collect_object_types(krate, inner, out);
        }
        _ => {}
    }
}

fn web_supported(krate: &Crate<'_>, function: &RustFunction) -> bool {
    let ok = |ty: &TypeRef| {
        !matches!(ty, TypeRef::Activity | TypeRef::SharedRef)
            && !ty.any(&|t| matches!(t, TypeRef::Named(name) if krate.is_listener(name)))
    };
    function.parameters.iter().all(|p| ok(&p.ty)) && ok(&function.returns)
}

fn web_function(
    krate: &Crate<'_>,
    function: &RustFunction,
    registry: &str,
    used: &mut BTreeSet<String>,
    inputs: &str,
) -> Result<String, String> {
    let mut notes = Vec::new();
    let has_i64 = |ty: &TypeRef| ty.any(&|t| matches!(t, TypeRef::Scalar("i64")));
    if function.parameters.iter().any(|p| has_i64(&p.ty)) || has_i64(&function.returns) {
        notes.push(I64_NOTE.to_string());
    }
    let mut out = String::new();
    out.push_str(&doc("  ", function.doc.as_deref(), &notes));
    let params: Vec<String> = function
        .parameters
        .iter()
        .enumerate()
        .map(|(index, p)| {
            let optional = if index >= function.min_arity() { "?" } else { "" };
            format!(
                "{}{optional}: {}",
                parameter_name(&p.js_name),
                ts_type(&p.ty, used, Some(inputs))
            )
        })
        .collect();
    let encode = function
        .parameters
        .iter()
        .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
        .collect::<Result<Vec<_>, _>>()?
        .join(" ");
    let decode = web_codec::decode_type(krate, &function.returns)?;
    if function.returns == TypeRef::Unit {
        writeln!(
            out,
            "  {0}({1}) {{ const w = new Writer(); {2}; rexWebInvoke({3}, {4}, w.toUint8Array()); }},",
            function.js_name,
            params.join(", "),
            encode,
            registry,
            encode_string(&function.js_name),
        )
        .unwrap();
    } else {
        writeln!(
            out,
            "  {0}({1}) {{ const w = new Writer(); {2}; const bytes = rexWebInvoke({3}, {4}, w.toUint8Array()); const r = new Reader(bytes); return {5}; }},",
            function.js_name,
            params.join(", "),
            encode,
            registry,
            encode_string(&function.js_name),
            decode,
        )
        .unwrap();
    }
    Ok(out)
}

fn encode_string(value: &str) -> String {
    serde_json::to_string(value).unwrap()
}