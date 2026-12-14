//! Plain JavaScript value snippets for generated `.gen.web.ts` (no TypeScript codec).

use super::module_files::ts_type;
use crate::spec::Crate;
use rex_decl::names::lower_camel;
use rex_decl::{CaseStyle, RustType, Shape, TypeRef, UnionCase};
use std::collections::BTreeSet;
use std::fmt::Write;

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
    decode_type_with(krate, ty, None, &mut BTreeSet::new())
}

pub fn decode_type_in_namespace(krate: &Crate<'_>, ty: &TypeRef, inputs: &str) -> Result<String, String> {
    decode_type_with(krate, ty, Some(inputs), &mut BTreeSet::new())
}

/// Invoke a typed `addListener` callback from the plain JavaScript event payload.
pub fn decode_event_payload(krate: &Crate<'_>, ty: &TypeRef) -> Result<String, String> {
    if *ty == TypeRef::Unit {
        return Ok("listener()".to_string());
    }
    let cast = decode_type_with(krate, ty, None, &mut BTreeSet::new())?;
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

fn decode_type_with(
    krate: &Crate<'_>,
    ty: &TypeRef,
    inputs: Option<&str>,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    Ok(match ty {
        TypeRef::Scalar(name) => match *name {
            "bool" => "(__out as boolean)".to_string(),
            "u64" => "(__out as bigint)".to_string(),
            "i64" => "(__out as number)".to_string(),
            _ => "(__out as number)".to_string(),
        },
        TypeRef::String | TypeRef::Url => "(__out as string)".to_string(),
        TypeRef::Bytes | TypeRef::Buffer => "(__out as Uint8Array)".to_string(),
        TypeRef::Date => "(__out as Date)".to_string(),
        TypeRef::Optional(inner) => format!(
            "((__out as null) === null ? null : {})",
            decode_type_with(krate, inner, inputs, stack)?
        ),
        TypeRef::List(inner) => {
            let elem = decode_type_with(krate, inner, inputs, stack)?;
            if let Some(stripped) = elem.strip_prefix("(__out as ").and_then(|s| s.strip_suffix(')')) {
                format!("(__out as {stripped}[])")
            } else {
                format!("(__out as unknown[])")
            }
        }
        TypeRef::Map(inner) => format!(
            "(__out as Record<string, {}>)",
            ts_inner(krate, inner, stack)?
        ),
        TypeRef::Named(name) if krate.is_object(name) => format!("decode{name}(__out)"),
        TypeRef::Named(name) => decode_named_with(krate, name, inputs, stack)?,
        TypeRef::Unit => "undefined".to_string(),
        TypeRef::Activity | TypeRef::SharedRef => {
            "(() => { throw Object.assign(new Error(\"unsupported on web\"), { code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }); })()"
                .to_string()
        }
        TypeRef::Closure { .. } => "(__out as number)".to_string(),
    })
}

fn ts_inner(krate: &Crate<'_>, ty: &TypeRef, stack: &mut BTreeSet<String>) -> Result<String, String> {
    decode_type_with(krate, ty, None, stack).map(|e| e.replace("__out", "v"))
}

fn decode_named_with(
    krate: &Crate<'_>,
    name: &str,
    inputs: Option<&str>,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    let ts_name = inputs.map_or_else(|| name.to_string(), |namespace| format!("{namespace}.{name}"));
    if !stack.insert(name.to_string()) {
        return Ok(format!("(__out as {ts_name})"));
    }
    let rust_ty = krate
        .find(name)
        .ok_or_else(|| format!("unknown declared type `{name}` for web decode"))?;
    let out = match rust_ty {
        RustType::Record { .. } | RustType::Enum { .. } | RustType::Union { .. } => {
            Ok(format!("(__out as {ts_name})"))
        }
    };
    stack.remove(name);
    out
}

fn encode_named_with(
    krate: &Crate<'_>,
    name: &str,
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    let _ = (krate, name, var, stack);
    Ok(var.to_string())
}

fn encode_union_value(
    _krate: &Crate<'_>,
    _name: &str,
    _cases: &[UnionCase],
    var: &str,
    _stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    Ok(var.to_string())
}

fn decode_union_value(
    krate: &Crate<'_>,
    name: &str,
    _cases: &[UnionCase],
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    decode_named_with(krate, name, None, stack)
}

fn encode_shape_with(krate: &Crate<'_>, shape: &Shape, var: &str, stack: &mut BTreeSet<String>) -> Result<String, String> {
    encode_type_with(krate, &shape_to_typeref(shape), var, stack)
}

fn decode_shape_with(krate: &Crate<'_>, shape: &Shape, stack: &mut BTreeSet<String>) -> Result<String, String> {
    decode_type_with(krate, &shape_to_typeref(shape), None, stack)
}

fn shape_to_typeref(shape: &Shape) -> TypeRef {
    match shape {
        Shape::Scalar(name) => TypeRef::Scalar(name),
        Shape::String | Shape::Url => TypeRef::String,
        Shape::Data => TypeRef::Bytes,
        Shape::Date => TypeRef::Date,
        Shape::Activity => TypeRef::Activity,
        Shape::Optional(inner) => TypeRef::Optional(Box::new(shape_to_typeref(inner))),
        Shape::Array(inner) => TypeRef::List(Box::new(shape_to_typeref(inner))),
        Shape::Dictionary(inner) => TypeRef::Map(Box::new(shape_to_typeref(inner))),
        Shape::Named(name) => TypeRef::Named(name.clone()),
    }
}