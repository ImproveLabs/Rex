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
        "import {{ rexWebInvoke, rexWebDisposeObject }} from \"@improvelabs/rex/web\";\nimport {{ Reader, Writer }} from \"@improvelabs/rex/web\";"
    )
    .unwrap();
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

    writeln!(body, "export function decode{name}(r: Reader): {name} {{").unwrap();
    writeln!(body, "  return bind{name}(r.readI32());\n}}\n").unwrap();

    writeln!(body, "export function bind{name}(handle: number): {name} {{").unwrap();
    writeln!(
        body,
        "  const dispose = () => rexWebDisposeObject(REX_REGISTRY, handle);"
    )
    .unwrap();
    writeln!(
        body,
        "  const call = (member: string, writeArgs: (w: Writer) => void) => {{"
    )
    .unwrap();
    writeln!(body, "    const w = new Writer();").unwrap();
    writeln!(body, "    w.writeI32(handle);").unwrap();
    writeln!(body, "    writeArgs(w);").unwrap();
    writeln!(
        body,
        "    return rexWebInvoke(REX_REGISTRY, member, w.toUint8Array());"
    )
    .unwrap();
    writeln!(body, "  }};\n").unwrap();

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
        let encode = function
            .parameters
            .iter()
            .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
            .collect::<Result<Vec<_>, _>>()?
            .join(" ");
        let decode = web_codec::decode_type(krate, &function.returns)?;
        let write_args = if encode.is_empty() {
            "() => {}".to_string()
        } else {
            format!("(w) => {{ {encode} }}")
        };
        if function.returns == TypeRef::Unit {
            writeln!(
                body,
                "    {0}({1}) {{ call({2}, {3}); }},",
                function.js_name,
                params.join(", "),
                encode_string(&function.js_name),
                write_args,
            )
            .unwrap();
        } else if function.is_getter {
            writeln!(
                body,
                "    get {0}() {{ const bytes = call({1}, () => {{}}); const r = new Reader(bytes); return {2}; }},",
                function.js_name,
                encode_string(&function.js_name),
                decode,
            )
            .unwrap();
        } else {
            writeln!(
                body,
                "    {0}({1}) {{ const bytes = call({2}, {3}); const r = new Reader(bytes); return {4}; }},",
                function.js_name,
                params.join(", "),
                encode_string(&function.js_name),
                write_args,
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