//! `<Module>.gen.web.ts`: the web implementation of a module's TypeScript API (calls wasm through `rexWebInvoke`).

use super::module_files::{doc, parameter_name, ts_type, visible, I64_NOTE};
use super::web_codec;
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
        if !visible(module).any(|m| m.on_web()) {
            continue;
        }
        out.insert(
            format!("{}.gen.web.ts", module.name),
            module_file(krate, header, module)?,
        );
    }
    Ok(out)
}

fn web_ts_type(ty: &TypeRef, used: &mut BTreeSet<String>) -> String {
    match ty {
        TypeRef::Buffer => "Uint8Array".to_string(),
        _ => ts_type(ty, used, None),
    }
}

fn function_decode_body(decode_return: &str, buffer_params: &[String]) -> String {
    if buffer_params.is_empty() {
        return format!("return {decode_return};");
    }
    let mut body = format!("const __ret = {decode_return};");
    for name in buffer_params {
        write!(
            &mut body,
            " if (!r.atEnd) {{ const __updated = r.readBytes(); {name}.set(__updated.subarray(0, {name}.length)); }}"
        )
        .unwrap();
    }
    body.push_str(" return __ret;");
    body
}

fn module_file(krate: &Crate<'_>, header: &str, module: &ModuleDecl) -> Result<String, String> {
    let name = &module.name;
    let js_name = &module.js_name;
    let mut used = BTreeSet::new();
    let mut body = String::new();
    let registry = encode_string(js_name);

    writeln!(
        body,
        "import {{ rexWebInvoke, rexWebInvokeAsync, rexWebAddModuleListener, rexWebRetainClosure }} from \"@improvelabs/rex/web\";\nimport {{ Reader, Writer }} from \"@improvelabs/rex/web\";"
    )
    .unwrap();
    writeln!(
        body,
        "import type {{ {name}Events, {name}Module }} from \"./{name}.gen\";\n"
    )
    .unwrap();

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
                let buffer_params: Vec<String> = member
                    .parameters
                    .iter()
                    .filter(|p| p.ty == TypeRef::Buffer)
                    .map(|p| parameter_name(&p.js_name))
                    .collect();
                let params: Vec<String> = member
                    .parameters
                    .iter()
                    .map(|p| format!("{}: {}", parameter_name(&p.js_name), web_ts_type(&p.ty, &mut used)))
                    .collect();
                let encode = member
                    .parameters
                    .iter()
                    .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
                    .collect::<Result<Vec<_>, _>>()?
                    .join(" ");
                let decode = web_codec::decode_type(krate, &member.returns)?;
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
                    let decode_body = function_decode_body(&decode, &buffer_params);
                    writeln!(
                        body,
                        "  {0}({1}) {{ const w = new Writer(); {2}; const bytes = rexWebInvoke({3}, {4}, w.toUint8Array()); const r = new Reader(bytes); {5} }},",
                        member.js_name,
                        params.join(", "),
                        encode,
                        registry,
                        encode_string(&member.js_name),
                        decode_body,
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
                    web_codec::decode_type(krate, &member.returns)?,
                )
                .unwrap();
                writeln!(body, "  }},").unwrap();
                if settable {
                    writeln!(
                        body,
                        "  set {0}(value) {{ const w = new Writer(); {1}; rexWebInvoke({2}, {3}, w.toUint8Array()); }},",
                        member.js_name,
                        web_codec::encode_type(krate, &member.returns, "value")?,
                        registry,
                        encode_string(&member.js_name),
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
            "  addListener<E extends keyof {name}Events>(event: E, listener: {name}Events[E]) {{"
        )
        .unwrap();
        writeln!(
            body,
            "    return rexWebAddModuleListener({registry}, event as string, (bytes) => {{"
        )
        .unwrap();
        writeln!(body, "      switch (event) {{").unwrap();
        for event in &events {
            let invoke = if event.payload() == &TypeRef::Unit {
                "listener()".to_string()
            } else {
                format!(
                    "{{ const r = new Reader(bytes); listener({}); }}",
                    web_codec::decode_type(krate, event.payload())?
                )
            };
            writeln!(
                body,
                "        case {0:?}: {1}; break;",
                event.js_name,
                invoke
            )
            .unwrap();
        }
        writeln!(body, "      }}").unwrap();
        writeln!(body, "    }});").unwrap();
        writeln!(body, "  }},").unwrap();
    }

    for member in visible(module).filter(|m| m.is_async && m.on_web()) {
        if matches!(member.kind, MemberKind::Event { .. }) {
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
                    .map(|p| web_codec::encode_type(krate, &p.ty, &parameter_name(&p.js_name)))
                    .collect::<Result<Vec<_>, _>>()?
                    .join(" ");
                let decode = web_codec::decode_type(krate, &member.returns)?;
                writeln!(
                    body,
                    "  async {0}({1}) {{ const w = new Writer(); {2}; const bytes = await rexWebInvokeAsync({3}, {4}, w.toUint8Array()); const r = new Reader(bytes); return {5}; }},",
                    member.js_name,
                    params.join(", "),
                    encode,
                    registry,
                    encode_string(&member.js_name),
                    decode,
                )
                .unwrap();
            }
            _ => {}
        }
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