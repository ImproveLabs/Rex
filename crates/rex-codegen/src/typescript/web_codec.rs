//! Plain JavaScript value snippets for generated `.gen.web.ts` (no TypeScript codec).

use super::module_files::ts_type;
use crate::spec::Crate;
use rex_decl::TypeRef;
use std::collections::BTreeSet;

/// Unsupported signatures must fail before retaining closures or building an argument list.
pub fn unsupported(krate: &Crate<'_>, ty: &TypeRef, name: &str) -> Option<String> {
    ty.any(&|t| match t {
        TypeRef::Named(n) => krate.is_listener(n),
        TypeRef::Activity | TypeRef::SharedRef | TypeRef::Closure { is_async: true, .. } => true,
        _ => false,
    }).then(|| format!(
        r#"throw Object.assign(new Error("{name} is not supported on web"), {{ code: "ERR_REX_UNSUPPORTED_PLATFORM" }});"#
    ))
}

pub fn closure_bind(krate: &Crate<'_>, ty: &TypeRef, var: &str, temp: &str) -> Result<String, String> {
    let retain = encode_type(krate, ty, var)?;
    Ok(format!("const {temp} = {retain};"))
}

/// Use the public output types, since RexInputs permits omitted optional fields.
pub fn decode_output(krate: &Crate<'_>, ty: &TypeRef, used: &mut BTreeSet<String>) -> Result<String, String> {
    Ok(match ty {
        TypeRef::Named(name) if krate.is_object(name) => format!("decode{name}(__out)"),
        TypeRef::Optional(inner) if contains_object(krate, inner) => {
            format!("(__out == null ? null : {})", decode_output(krate, inner, used)?)
        }
        TypeRef::List(inner) if contains_object(krate, inner) => {
            format!("(__out as unknown[]).map((__out) => {})", decode_output(krate, inner, used)?)
        }
        TypeRef::Unit => "undefined".to_string(),
        TypeRef::Buffer => "(__out as Uint8Array)".to_string(),
        TypeRef::Activity | TypeRef::SharedRef => {
            r#"(() => { throw Object.assign(new Error("unsupported on web"), { code: "ERR_REX_UNSUPPORTED_PLATFORM" }); })()"#.to_string()
        }
        _ => format!("(__out as {})", ts_type(ty, used, None)),
    })
}

fn contains_object(krate: &Crate<'_>, ty: &TypeRef) -> bool {
    ty.any(&|t| matches!(t, TypeRef::Named(name) if krate.is_object(name)))
}

/// Invoke a typed `addListener` callback from the plain JavaScript event payload.
pub fn decode_event_payload(krate: &Crate<'_>, ty: &TypeRef, used: &mut BTreeSet<String>) -> Result<String, String> {
    if *ty == TypeRef::Unit {
        return Ok("listener()".to_string());
    }
    let cast = decode_output(krate, ty, used)?;
    Ok(format!("listener({})", cast.replace("__out", "payload")))
}

pub fn encode_type(krate: &Crate<'_>, ty: &TypeRef, var: &str) -> Result<String, String> {
    if let Some(error) = unsupported(krate, ty, var) {
        return Err(error);
    }
    match ty {
        TypeRef::Closure { parameters, result, .. } => {
            let invoke = if parameters.is_empty() {
                format!("{var}()")
            } else {
                let args = (0..parameters.len()).map(|i| format!("arg_{i}")).collect::<Vec<_>>().join(", ");
                format!("{var}({args})")
            };
            let mut read_args = Vec::new();
            for (index, param) in parameters.iter().enumerate() {
                let ts = ts_type(param, &mut BTreeSet::new(), None);
                read_args.push(format!("const arg_{index} = args[{index}] as {ts};"));
            }
            let body = if **result == TypeRef::Unit {
                format!("{read} {invoke};", read = read_args.join(" "), invoke = invoke)
            } else {
                format!("{read} return {invoke};", read = read_args.join(" "), invoke = invoke)
            };
            Ok(format!("rexWebRetainClosure((...args) => {{ {body} }})"))
        }
        TypeRef::Named(name) if krate.is_object(name) => Ok(format!("encode{name}({var})")),
        TypeRef::Optional(inner) if contains_object(krate, inner) => {
            Ok(format!("({var} == null ? null : {})", encode_type(krate, inner, var)?))
        }
        TypeRef::List(inner) if contains_object(krate, inner) => {
            Ok(format!("{var}.map((item) => {})", encode_type(krate, inner, "item")?))
        }
        TypeRef::Unit => Ok(String::new()),
        _ => Ok(var.to_string()),
    }
}
