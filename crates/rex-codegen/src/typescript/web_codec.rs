//! Plain JavaScript value snippets for generated `.gen.web.ts` (no TypeScript codec).

use super::module_files::ts_type;
use crate::spec::Crate;
use rex_decl::TypeRef;
use std::collections::BTreeSet;

/// Expression passed as a wasm invoke argument (plain JS value).
pub fn encode_type(krate: &Crate<'_>, ty: &TypeRef, var: &str) -> Result<String, String> {
    encode_type_with(krate, ty, var, &mut BTreeSet::new())
}

/// `const <temp> = rexWebRetainClosure(...)` for a closure parameter.
pub fn closure_bind(krate: &Crate<'_>, ty: &TypeRef, var: &str, temp: &str) -> Result<String, String> {
    match ty {
        TypeRef::Closure { parameters, result, is_async } if !*is_async => {
            let retain = encode_type_with(krate, ty, var, &mut BTreeSet::new())?;
            Ok(format!("const {temp} = {retain};"))
        }
        TypeRef::Closure { is_async: true, .. } => Ok(format!(
            "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )),
        _ => Ok(String::new()),
    }
}

/// Expression that reads the wasm invoke return value.
pub fn decode_type(krate: &Crate<'_>, ty: &TypeRef) -> Result<String, String> {
    decode_output(krate, ty, &mut BTreeSet::new())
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
pub fn decode_event_payload(krate: &Crate<'_>, ty: &TypeRef) -> Result<String, String> {
    if *ty == TypeRef::Unit {
        return Ok("listener()".to_string());
    }
    let cast = decode_type(krate, ty)?;
    Ok(format!("listener({})", cast.replace("__out", "payload")))
}

fn encode_type_with(
    krate: &Crate<'_>,
    ty: &TypeRef,
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    match ty {
        TypeRef::Closure { parameters, result, is_async } => {
            if *is_async {
                return Ok(format!(
                    "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
                ));
            }
            let invoke = if parameters.is_empty() {
                format!("{var}()")
            } else {
                let args = (0..parameters.len())
                    .map(|i| format!("arg_{i}"))
                    .collect::<Vec<_>>()
                    .join(", ");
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
        TypeRef::Named(name) if krate.is_listener(name) => Ok(format!(
            "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )),
        TypeRef::Activity | TypeRef::SharedRef => Ok(format!(
            "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )),
        TypeRef::Unit => Ok(String::new()),
        _ => Ok(var.to_string()),
    }
}
