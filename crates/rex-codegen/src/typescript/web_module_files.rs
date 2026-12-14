//! `<Module>.gen.web.ts`: the web implementation of a module's TypeScript API (calls wasm through `rexWebInvoke`).

use super::module_files::{doc, parameter_name, ts_type, visible, I64_NOTE};
use crate::spec::Crate;
use rex_decl::{Member, MemberKind, ModuleDecl, TypeRef};
use std::collections::BTreeSet;
use std::fmt::Write;

pub fn files(
    krate: &Crate<'_>,
    header: &str,
    modules: &[&ModuleDecl],
) -> Result<std::collections::BTreeMap<String, String>, String> {
    let mut out = std::collections::BTreeMap::new();
    for module in modules {
        if module.audience == rex_decl::Audience::Rs {
            continue;
        }
        out.insert(
            format!("{}.gen.web.ts", module.name),
            module_file(krate, header, module)?,
        );
    }
    Ok(out)
}

fn module_file(krate: &Crate<'_>, header: &str, module: &ModuleDecl) -> Result<String, String> {
    let name = &module.name;
    let js_name = &module.js_name;
    let mut used = BTreeSet::new();
    let mut body = String::new();
    let registry = encode_string(js_name);

    writeln!(
        body,
        "import {{ rexWebInvoke }} from \"@improvelabs/rex/web\";\nimport {{ Reader, Writer }} from \"@improvelabs/rex/web\";"
    )
    .unwrap();
    writeln!(
        body,
        "import type {{ {name}Events, {name}Module }} from \"./{name}.gen\";\n"
    )
    .unwrap();

    let unsupported = |what: &str| {
        format!(
            "throw Object.assign(new Error(\"{what} is not supported on web yet\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )
    };

    body.push_str(&doc("", Some(&format!("Web runtime for `{name}` (wasm).")), &[]));
    writeln!(body, "export const {name}: {name}Module & {{ name: string }} = {{").unwrap();
    writeln!(body, "  name: {registry},").unwrap();

    for member in visible(module) {
        if !member.on_web() {
            continue;
        }
        if member.is_async || matches!(member.kind, MemberKind::Event { .. }) {
            continue;
        }
        match member.kind {
            MemberKind::Function => {
                body.push_str(&doc("  ", member.doc.as_deref(), &web_notes(member)));
                let params: Vec<String> = member
                    .parameters
                    .iter()
                    .map(|p| format!("{}: {}", parameter_name(&p.js_name), ts_type(&p.ty, &mut used, None)))
                    .collect();
                let encode = member
                    .parameters
                    .iter()
                    .map(|p| encode_one(&p.ty, &parameter_name(&p.js_name)))
                    .collect::<Vec<_>>()
                    .join(" ");
                let decode = decode_return(&member.returns)?;
                if member.returns == TypeRef::Unit {
                    writeln!(
                        body,
                        "  {0}({1}) {{ const w = new Writer(); {2}; rexWebInvoke({3}, {4}, w.toUint8Array()); }},",
                        member.js_name,
                        params.join(", "),
                        encode,
                        registry,
                        encode_string(&member.js_name),
                    )
                    .unwrap();
                } else {
                    writeln!(
                        body,
                        "  {0}({1}) {{ const w = new Writer(); {2}; const bytes = rexWebInvoke({3}, {4}, w.toUint8Array()); const r = new Reader(bytes); return {5}; }},",
                        member.js_name,
                        params.join(", "),
                        encode,
                        registry,
                        encode_string(&member.js_name),
                        decode,
                    )
                    .unwrap();
                }
            }
            MemberKind::Property { settable } => {
                body.push_str(&doc("  ", member.doc.as_deref(), &web_notes(member)));
                writeln!(body, "  get {0}() {{", member.js_name).unwrap();
                writeln!(
                    body,
                    "    const bytes = rexWebInvoke({0}, {1}, new Uint8Array(0)); const r = new Reader(bytes); return {2};",
                    registry,
                    encode_string(&member.js_name),
                    decode_return(&member.returns)?,
                )
                .unwrap();
                writeln!(body, "  }},").unwrap();
                if settable {
                    writeln!(
                        body,
                        "  set {0}(value) {{ const w = new Writer(); {1}; rexWebInvoke({2}, {3}, w.toUint8Array()); }},",
                        member.js_name,
                        encode_one(&member.returns, "value"),
                        registry,
                        encode_string(&format!("set:{}", member.js_name)),
                    )
                    .unwrap();
                }
            }
            MemberKind::Event { .. } => {}
        }
    }

    let events: Vec<_> = visible(module).filter(|m| matches!(m.kind, MemberKind::Event { .. })).collect();
    if !events.is_empty() {
        body.push_str(&doc("  ", Some("Listens to one of the module's events (web)."), &[]));
        writeln!(
            body,
            "  addListener<E extends keyof {name}Events>(_event: E, _listener: {name}Events[E]) {{ return {{ remove() {{}} }}; }},"
        )
        .unwrap();
    }

    // async members throw
    for member in visible(module).filter(|m| m.is_async) {
        writeln!(
            body,
            "  async {0}() {{ {1} }},",
            member.js_name,
            unsupported(&format!("async member `{0}`", member.js_name))
        )
        .unwrap();
    }

    body.push_str("};\n");
    let mut out = format!("// {header}\n");
    out.push_str(&body);
    Ok(out)
}

fn web_notes(member: &Member) -> Vec<String> {
    let mut notes = Vec::new();
    let i64 = |ty: &TypeRef| ty.any(&|t| matches!(t, TypeRef::Scalar("i64")));
    if member.parameters.iter().any(|p| i64(&p.ty)) || i64(&member.returns) {
        notes.push(I64_NOTE.to_string());
    }
    notes
}

fn encode_string(value: &str) -> String {
    serde_json::to_string(value).unwrap()
}

pub(crate) fn encode_one(ty: &TypeRef, var: &str) -> String {
    match ty {
        TypeRef::Scalar(name) => match name.as_ref() {
            "bool" => format!("w.writeBool({var});"),
            "f32" | "f64" => format!("w.writeF64({var});"),
            "u64" => format!("w.writeF64(Number({var}));"),
            _ => format!("w.writeI32({var});"),
        },
        TypeRef::String | TypeRef::Url => format!("w.writeString({var});"),
        TypeRef::Bytes => format!("w.writeBytes({var});"),
        TypeRef::Date => format!("w.writeDate({var});"),
        TypeRef::Optional(inner) => format!(
            "w.writeOptional({var}, (v) => {{ {enc} }});",
            enc = encode_one(inner, "v")
        ),
        TypeRef::List(inner) => format!(
            "w.writeList({var}, (v) => {{ {enc} }});",
            enc = encode_one(inner, "v")
        ),
        TypeRef::Map(inner) => format!(
            "w.writeStringMap({var}, (v) => {{ {enc} }});",
            enc = encode_one(inner, "v")
        ),
        TypeRef::Named(name) => format!(
            "w.writeRecord({var}, () => {{ throw new Error(\"encode {name}\"); }});"
        ),
        TypeRef::Unit => String::new(),
        TypeRef::Activity | TypeRef::Buffer | TypeRef::SharedRef => {
            format!("throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});")
        }
        TypeRef::Closure { .. } => {
            "throw Object.assign(new Error(\"closures are not supported on web\"), { code: \"ERR_REX_UNSUPPORTED_PLATFORM\" });".to_string()
        }
    }
}

pub(crate) fn decode_return(ty: &TypeRef) -> Result<String, String> {
    Ok(match ty {
        TypeRef::Scalar(name) => match name.as_ref() {
            "bool" => "r.readBool()".to_string(),
            "f32" | "f64" => "r.readF64()".to_string(),
            "u64" => "BigInt(r.readF64())".to_string(),
            _ => "r.readI32()".to_string(),
        },
        TypeRef::String | TypeRef::Url => "r.readString()".to_string(),
        TypeRef::Bytes => "r.readBytes()".to_string(),
        TypeRef::Date => "r.readDate()".to_string(),
        TypeRef::Optional(inner) => format!(
            "r.readOptional(() => {})",
            decode_return(inner)?
        ),
        TypeRef::List(inner) => format!(
            "r.readList(() => {})",
            decode_return(inner)?
        ),
        TypeRef::Map(inner) => format!(
            "r.readStringMap(() => {})",
            decode_return(inner)?
        ),
        TypeRef::Named(name) => format!("r.readRecord(() => {{ throw new Error(\"decode {name}\"); }})"),
        TypeRef::Unit => String::new(),
        TypeRef::Activity | TypeRef::Buffer | TypeRef::SharedRef | TypeRef::Closure { .. } => {
            "(() => { throw Object.assign(new Error(\"unsupported on web\"), { code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }); })()".to_string()
        }
    })
}