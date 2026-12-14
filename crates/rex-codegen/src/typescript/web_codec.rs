//! Expo binary encode/decode snippets for generated `.gen.web.ts` files.

use crate::spec::Crate;
use rex_decl::names::lower_camel;
use rex_decl::{CaseStyle, RustType, Shape, TypeRef, UnionCase};
use std::collections::BTreeSet;
use std::fmt::Write;

pub fn encode_type(krate: &Crate<'_>, ty: &TypeRef, var: &str) -> Result<String, String> {
    encode_type_with(krate, ty, var, &mut BTreeSet::new())
}

pub fn decode_type(krate: &Crate<'_>, ty: &TypeRef) -> Result<String, String> {
    decode_type_with(krate, ty, &mut BTreeSet::new())
}

fn encode_type_with(
    krate: &Crate<'_>,
    ty: &TypeRef,
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    match ty {
        TypeRef::Scalar(name) => super::scalar_wire::encode_expr(var, name)
            .ok_or_else(|| format!("unsupported scalar `{name}` on web")),
        TypeRef::String | TypeRef::Url => Ok(format!("w.writeString({var});")),
        TypeRef::Bytes => Ok(format!("w.writeBytes({var});")),
        TypeRef::Date => Ok(format!("w.writeDate({var});")),
        TypeRef::Optional(inner) => Ok(format!(
            "w.writeOptional({var}, (v) => {{ {} }});",
            encode_type_with(krate, inner, "v", stack)?
        )),
        TypeRef::List(inner) => Ok(format!(
            "w.writeList({var}, (v) => {{ {} }});",
            encode_type_with(krate, inner, "v", stack)?
        )),
        TypeRef::Map(inner) => Ok(format!(
            "w.writeStringMap({var}, (v) => {{ {} }});",
            encode_type_with(krate, inner, "v", stack)?
        )),
        TypeRef::Named(name) if krate.is_object(name) => {
            Ok(format!("w.writeI32(encode{name}({var}));"))
        }
        TypeRef::Named(name) if krate.is_listener(name) => Ok(format!(
            "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )),
        TypeRef::Named(name) => encode_named_with(krate, name, var, stack),
        TypeRef::Unit => Ok(String::new()),
        TypeRef::Buffer => Ok(format!("w.writeBytes({var});")),
        TypeRef::Activity | TypeRef::SharedRef => Ok(format!(
            "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
        )),
        TypeRef::Closure { parameters, result, is_async } => {
            if *is_async {
                return Ok(format!(
                    "throw Object.assign(new Error(\"{var} is not supported on web\"), {{ code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }});"
                ));
            }
            let mut read_args = Vec::new();
            for (index, ty) in parameters.iter().enumerate() {
                let name = format!("arg_{index}");
                let read = decode_type_with(krate, ty, stack)?;
                read_args.push(format!("const {name} = {read};"));
            }
            let invoke = if parameters.is_empty() {
                format!("{var}()")
            } else {
                format!("{var}({})", (0..parameters.len()).map(|i| format!("arg_{i}")).collect::<Vec<_>>().join(", "))
            };
            let write_result = if **result == TypeRef::Unit {
                format!("{invoke}; return new Uint8Array(0);")
            } else {
                let encode = encode_type_with(krate, result, "value", stack)?.replace("w.write", "out.write");
                format!("const value = {invoke}; const out = new Writer(); {encode}; return out.toUint8Array();")
            };
            Ok(format!(
                "w.writeI32(rexWebRetainClosure((bytes) => {{ const r = new Reader(bytes); {}; {} }}));",
                read_args.join(" "),
                write_result
            ))
        }
    }
}

fn decode_type_with(krate: &Crate<'_>, ty: &TypeRef, stack: &mut BTreeSet<String>) -> Result<String, String> {
    Ok(match ty {
        TypeRef::Scalar(name) => super::scalar_wire::decode_expr(name)
            .ok_or_else(|| format!("unsupported scalar `{name}` on web"))?
            .to_string(),
        TypeRef::String | TypeRef::Url => "r.readString()".to_string(),
        TypeRef::Bytes => "r.readBytes()".to_string(),
        TypeRef::Date => "r.readDate()".to_string(),
        TypeRef::Optional(inner) => format!(
            "r.readOptional(() => {})",
            decode_type_with(krate, inner, stack)?
        ),
        TypeRef::List(inner) => format!("r.readList(() => {})", decode_type_with(krate, inner, stack)?),
        TypeRef::Map(inner) => format!(
            "r.readStringMap(() => {})",
            decode_type_with(krate, inner, stack)?
        ),
        TypeRef::Named(name) if krate.is_object(name) => format!("decode{name}(r)"),
        TypeRef::Named(name) => decode_named_with(krate, name, stack)?,
        TypeRef::Unit => String::new(),
        TypeRef::Buffer => "r.readBytes()".to_string(),
        TypeRef::Activity | TypeRef::SharedRef => {
            "(() => { throw Object.assign(new Error(\"unsupported on web\"), { code: \"ERR_REX_UNSUPPORTED_PLATFORM\" }); })()"
                .to_string()
        }
        TypeRef::Closure { .. } => "(() => { throw new Error(\"closures decode in wasm\"); })()".to_string(),
    })
}

fn encode_named_with(
    krate: &Crate<'_>,
    name: &str,
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    if !stack.insert(name.to_string()) {
        return Ok(format!("w.writeRecord({var}, () => {{ /* {name} */ }});"));
    }
    let rust_ty = krate
        .find(name)
        .ok_or_else(|| format!("unknown declared type `{name}` for web encode"))?;
    let out = match rust_ty {
        RustType::Record { fields, .. } => {
            let parts: Vec<String> = fields
                .iter()
                .map(|(field, shape)| {
                    let field_var = format!("{var}.{}", lower_camel(field));
                    encode_shape_with(krate, shape, &field_var, stack)
                })
                .collect::<Result<_, _>>()?;
            Ok(format!("w.writeRecord({var}, () => {{ {} }});", parts.join(" ")))
        }
        RustType::Enum { .. } => Ok(format!("w.writeString({var});")),
        RustType::Union { cases, .. } => encode_union_value(krate, name, cases, var, stack),
    };
    stack.remove(name);
    out
}

fn decode_named_with(krate: &Crate<'_>, name: &str, stack: &mut BTreeSet<String>) -> Result<String, String> {
    if !stack.insert(name.to_string()) {
        return Ok(format!("r.readRecord(() => ({{}} as {name}))"));
    }
    let rust_ty = krate
        .find(name)
        .ok_or_else(|| format!("unknown declared type `{name}` for web decode"))?;
    let out = match rust_ty {
        RustType::Record { fields, .. } => {
            let parts: Vec<String> = fields
                .iter()
                .map(|(field, shape)| -> Result<String, String> {
                    let id = lower_camel(field);
                    Ok(format!("{id}: {}", decode_shape_with(krate, shape, stack)?))
                })
                .collect::<Result<Vec<_>, _>>()?;
            Ok(format!("r.readRecord(() => ({{ {} }}))", parts.join(", ")))
        }
        RustType::Enum { .. } => Ok("r.readString()".to_string()),
        RustType::Union { cases, .. } => decode_union_value(krate, name, cases, stack),
    };
    stack.remove(name);
    out
}

fn encode_shape_with(krate: &Crate<'_>, shape: &Shape, var: &str, stack: &mut BTreeSet<String>) -> Result<String, String> {
    encode_type_with(krate, &shape_to_typeref(shape), var, stack)
}

fn decode_shape_with(krate: &Crate<'_>, shape: &Shape, stack: &mut BTreeSet<String>) -> Result<String, String> {
    decode_type_with(krate, &shape_to_typeref(shape), stack)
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

fn encode_union_value(
    krate: &Crate<'_>,
    name: &str,
    cases: &[UnionCase],
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    let tag = krate.union_tag(name).expect("union has a tag");
    let tag_prop = lower_camel(&tag.name);
    let mut arms = String::new();
    for (index, case) in cases.iter().enumerate() {
        let discriminant = rex_decl::names::raw_value(&case.name);
        let keyword = if index == 0 { "if" } else { "else if" };
        writeln!(
            arms,
            "{keyword} ({var}.{tag} === {discrim}) {{ w.writeI32({index}); {payload} }}",
            keyword = keyword,
            var = var,
            tag = tag_prop,
            discrim = serde_json::to_string(&discriminant).unwrap(),
            index = index,
            payload = encode_union_payload(krate, case, var, stack)?
        )
        .unwrap();
    }
    Ok(format!(
        "{{ {arms} else {{ throw Object.assign(new Error(\"unknown {name} case\"), {{ code: \"ERR_REX_ARGUMENT\" }}); }} }}"
    ))
}

fn encode_union_payload(
    krate: &Crate<'_>,
    case: &UnionCase,
    var: &str,
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    Ok(match case.style {
        CaseStyle::Unit => String::new(),
        CaseStyle::Tuple => {
            let (_, shape) = &case.values[0];
            let inner = format!("{var}.value");
            encode_shape_with(krate, shape, &inner, stack)?
        }
        CaseStyle::Named => case
            .values
            .iter()
            .map(|(field, shape)| {
                let inner = format!("{var}.{}", lower_camel(field));
                encode_shape_with(krate, shape, &inner, stack)
            })
            .collect::<Result<Vec<_>, _>>()?
            .join(" "),
    })
}

fn decode_union_value(
    krate: &Crate<'_>,
    name: &str,
    cases: &[UnionCase],
    stack: &mut BTreeSet<String>,
) -> Result<String, String> {
    let tag = krate.union_tag(name).expect("union has a tag");
    let tag_prop = lower_camel(&tag.name);
    let mut arms = String::new();
    for (index, case) in cases.iter().enumerate() {
        let discriminant = rex_decl::names::raw_value(&case.name);
        let payload = decode_union_payload(krate, case, stack)?;
        writeln!(
            arms,
            "case {index}: return {{ {tag}: {disc}{payload} }};",
            index = index,
            tag = tag_prop,
            disc = serde_json::to_string(&discriminant).unwrap(),
            payload = payload
        )
        .unwrap();
    }
    Ok(format!(
        "(() => {{ const index = r.readI32(); switch (index) {{ {arms} default: throw Object.assign(new Error(\"unknown {name} case\"), {{ code: \"ERR_REX_DECODE\" }}); }} }})()"
    ))
}

fn decode_union_payload(krate: &Crate<'_>, case: &UnionCase, stack: &mut BTreeSet<String>) -> Result<String, String> {
    Ok(match case.style {
        CaseStyle::Unit => String::new(),
        CaseStyle::Tuple => format!(", value: {}", decode_shape_with(krate, &case.values[0].1, stack)?),
        CaseStyle::Named => case
            .values
            .iter()
            .map(|(field, shape)| -> Result<String, String> {
                Ok(format!(", {}: {}", lower_camel(field), decode_shape_with(krate, shape, stack)?))
            })
            .collect::<Result<Vec<_>, _>>()?
            .join(""),
    })
}