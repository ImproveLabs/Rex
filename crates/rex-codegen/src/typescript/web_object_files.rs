//! `<Object>.gen.web.ts`: wasm handles and `Symbol.dispose` for `#[rex::object]` types.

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
    objects: &[&RustModuleDecl],
    _exports: &RustExports<'_>,
) -> Result<std::collections::BTreeMap<String, String>, String> {
    let mut out = std::collections::BTreeMap::new();
    for object in objects {
        out.insert(
            format!("{}.gen.web.ts", object.name),
            object_file(krate, header, object)?,
        );
    }
    Ok(out)
}

fn object_file(krate: &Crate<'_>, header: &str, object: &RustModuleDecl) -> Result<String, String> {
    let name = &object.name;
    let registry = encode_string(&object.js_name);
    let mut used = BTreeSet::new();
    let mut body = String::new();

    writeln!(
        body,
        "import {{ rexWebInvoke, rexWebDisposeObject }} from \"@improvelabs/rex/web\";"
    )
    .unwrap();
    for dep in super::web_rust_module_files::object_deps(krate, object) {
        if dep != *name {
            writeln!(body, r#"import {{ encode{dep}, decode{dep} }} from "./{dep}.gen.web.ts";"#).unwrap();
        }
    }
    writeln!(body, "import type {{ {name} }} from \"./types.gen\";\n").unwrap();

    writeln!(
        body,
        "const REX_HANDLE = Symbol(\"rexHandle\");\nconst REX_REGISTRY = {registry};\n"
    )
    .unwrap();

    writeln!(body, "export function encode{name}(value: {name}): number {{").unwrap();
    writeln!(
        body,
        "  const handle = (value as {name} & {{ [REX_HANDLE]?: number }})[REX_HANDLE];"
    )
    .unwrap();
    writeln!(
        body,
        "  if (handle === undefined) throw Object.assign(new Error(\"not a Rex {name} handle\"), {{ code: \"ERR_REX_ARGUMENT\" }});"
    )
    .unwrap();
    writeln!(body, "  return handle;\n}}\n").unwrap();

    writeln!(body, "export function decode{name}(value: unknown): {name} {{").unwrap();
    writeln!(body, "  return bind{name}(value as number);\n}}\n").unwrap();

    writeln!(body, "export function bind{name}(handle: number): {name} {{").unwrap();
    writeln!(
        body,
        "  const dispose = () => rexWebDisposeObject(REX_REGISTRY, handle);"
    )
    .unwrap();
    writeln!(
        body,
        "  const call = (member: string, ...args: unknown[]) => rexWebInvoke(REX_REGISTRY, member, handle, ...args);"
    )
    .unwrap();

    writeln!(body, "  return {{").unwrap();
    for function in &object.functions {
        if function.is_async {
            continue;
        }
        body.push_str(&doc("    ", function.doc.as_deref(), &object_notes(function)));
        let params: Vec<String> = function
            .parameters
            .iter()
            .map(|p| format!("{}: {}", parameter_name(&p.js_name), ts_type(&p.ty, &mut used, None)))
            .collect();
        if let Some(error) = function.parameters.iter().find_map(|p| web_codec::unsupported(krate, &p.ty, &p.js_name)) {
            writeln!(body, "    {}({}) {{ {error} }},", function.js_name, params.join(", ")).unwrap();
            continue;
        }
        let encodes = function
            .parameters
            .iter()
            .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
            .collect::<Result<Vec<_>, _>>()?;
        let param_names: Vec<String> = function
            .parameters
            .iter()
            .map(|p| parameter_name(&p.js_name))
            .collect();
        let invoke_tail = super::web_module_files::invoke_args(&encodes, &param_names);
        let call_args = if invoke_tail.is_empty() {
            encode_string(&function.js_name)
        } else {
            format!("{}, {}", encode_string(&function.js_name), invoke_tail)
        };
        let decode = web_codec::decode_output(krate, &function.returns, &mut used)?;
        if function.returns == TypeRef::Unit {
            writeln!(
                body,
                "    {0}({1}) {{ call({2}); }},",
                function.js_name,
                params.join(", "),
                call_args,
            )
            .unwrap();
        } else if function.is_getter {
            writeln!(
                body,
                "    get {0}() {{ const __out = call({1}); return {2}; }},",
                function.js_name,
                encode_string(&function.js_name),
                decode,
            )
            .unwrap();
        } else {
            writeln!(
                body,
                "    {0}({1}) {{ const __out = call({2}); return {3}; }},",
                function.js_name,
                params.join(", "),
                call_args,
                decode,
            )
            .unwrap();
        }
    }
    writeln!(body, "    dispose,").unwrap();
    writeln!(body, "    [Symbol.dispose]: dispose,").unwrap();
    writeln!(body, "    [REX_HANDLE]: handle,").unwrap();
    writeln!(body, "  }} as {name} & {{ [REX_HANDLE]: number }};\n}}\n").unwrap();

    let mut out = format!("// {header}\n");
    used.remove(name);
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

fn object_notes(function: &RustFunction) -> Vec<String> {
    let mut notes = Vec::new();
    let i64 = |ty: &TypeRef| ty.any(&|t| matches!(t, TypeRef::Scalar("i64")));
    if function.parameters.iter().any(|p| i64(&p.ty)) || i64(&function.returns) {
        notes.push(I64_NOTE.to_string());
    }
    notes
}

fn encode_string(value: &str) -> String {
    serde_json::to_string(value).unwrap()
}