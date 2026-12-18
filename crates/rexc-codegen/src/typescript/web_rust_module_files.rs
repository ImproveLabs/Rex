//! `<RustModule>.gen.web.ts`: wasm calls into pure-Rust modules (`REXC_WEB`).

use super::module_files::{doc, parameter_name, ts_type, I64_NOTE};
use super::web_codec;
use crate::project::RustExports;
use crate::spec::Crate;
use rexc_decl::{RustFunction, RustModuleDecl, TypeRef};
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
        out.insert(krate.ts_web_file(&module.name), module_file(krate, header, module, inputs)?);
    }
    Ok(out)
}

fn module_file(krate: &Crate<'_>, header: &str, module: &RustModuleDecl, inputs: &str) -> Result<String, String> {
    let name = parameter_name(&module.name);
    let mut used = BTreeSet::new();
    let mut body = String::new();
    let registry = encode_string(&module.js_name);

    let async_import = if module.functions.iter().any(|f| f.is_async) { ", rexcWebInvokeAsync" } else { "" };
    writeln!(body, r#"import {{ rexcWebInvoke{async_import} }} from "@improvelabs/rexc/web";"#).unwrap();
    writeln!(body, "import type {{ {name}Module }} from {:?};\n", krate.ts_import(&name)).unwrap();
    for object in super::web_handles::objects(krate, module) {
        writeln!(body, "import {{ encode{object}, decode{object} }} from \"{}\";", krate.web_wrapper(&object)).unwrap();
    }

    super::web_handles::helpers(krate, module, inputs, &mut used, &mut body)?;
    body.push_str(&doc("", Some(&format!("Web runtime for Rust module `{name}` (wasm).")), &[]));
    writeln!(body, "export const {name}: {name}Module = {{").unwrap();

    for function in &module.functions {
        body.push_str(&web_function(krate, function, Some(&registry), &mut used, inputs)?);
    }

    body.push_str("};\n");
    let mut out = format!("// {header}\n");
    if !used.is_empty() {
        writeln!(out, "import type {{ {} }} from {:?};", used.into_iter().collect::<Vec<_>>().join(", "), krate.ts_import("types"))
            .unwrap();
        out.push('\n');
    }
    out.push_str(&body);
    Ok(out)
}

pub(super) fn web_function(
    krate: &Crate<'_>,
    function: &RustFunction,
    registry: Option<&str>,
    used: &mut BTreeSet<String>,
    inputs: &str,
) -> Result<String, String> {
    let mut notes = Vec::new();
    let has_i64 = |ty: &TypeRef| ty.any(&|t| matches!(t, TypeRef::Scalar("i64")));
    if function.parameters.iter().any(|p| has_i64(&p.ty)) || has_i64(&function.returns) {
        notes.push(I64_NOTE.to_string());
    }
    let mut out = String::new();
    let indent = if registry.is_some() { "  " } else { "    " };
    let prefix = if function.is_async {
        "async "
    } else if function.is_getter {
        "get "
    } else {
        ""
    };
    out.push_str(&doc(indent, function.doc.as_deref(), &notes));
    let params: Vec<String> = function
        .parameters
        .iter()
        .enumerate()
        .map(|(index, p)| {
            let optional = if index >= function.min_arity() { "?" } else { "" };
            format!("{}{optional}: {}", parameter_name(&p.js_name), ts_type(&p.ty, used, Some(inputs)))
        })
        .collect();
    let signature = format!("{indent}{prefix}{}({})", function.js_name, params.join(", "));
    if let Some(error) = function.parameters.iter().find_map(|p| web_codec::unsupported(krate, &p.ty, &p.js_name)) {
        writeln!(out, "{signature} {{ {error} }},").unwrap();
        return Ok(out);
    }
    let encodes = function
        .parameters
        .iter()
        .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
        .collect::<Result<Vec<_>, _>>()?;
    let args = encodes.join(", ");
    let member = encode_string(&function.js_name);
    let call = match (registry, function.is_async) {
        (Some(registry), true) => {
            format!("await {}", super::web_module_files::rexc_web_invoke_async_call(registry, &member, &args))
        }
        (Some(registry), false) => super::web_module_files::rexc_web_invoke_call(registry, &member, &args),
        (None, is_async) => {
            let invoke = if is_async { "await callAsync" } else { "call" };
            let sep = if args.is_empty() { "" } else { ", " };
            format!("{invoke}({member}{sep}{args})")
        }
    };
    if function.returns == TypeRef::Unit {
        writeln!(out, "{signature} {{ {call}; }},").unwrap();
    } else {
        let decode = web_codec::decode_output(krate, &function.returns, used)?;
        writeln!(out, "{signature} {{ const __out = {call}; return {decode}; }},").unwrap();
    }
    Ok(out)
}

fn encode_string(value: &str) -> String {
    serde_json::to_string(value).unwrap()
}
