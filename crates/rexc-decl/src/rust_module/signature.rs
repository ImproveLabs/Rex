use syn::spanned::Spanned;
use syn::{GenericArgument, PathArguments, ReturnType, Type, TypePath};

use crate::module::{type_ref, Position};
use crate::{codes, Diagnostic, Result, TypeRef};

pub(super) fn parameter_type(ty: &Type) -> Result<TypeRef> {
    value_type(ty, true)
}

pub(super) fn return_type(output: &ReturnType) -> Result<(TypeRef, Option<Type>, Option<TypePath>)> {
    let ReturnType::Type(_, ty) = output else { return Ok((TypeRef::Unit, None, None)) };
    let Type::Path(path) = &**ty else { return Ok((value_type(ty, false)?, Some((**ty).clone()), None)) };
    let last = path.path.segments.last().unwrap();
    if last.ident != "Result" {
        return Ok((value_type(ty, false)?, Some((**ty).clone()), None));
    }
    let bad_result = |span| {
        Diagnostic::new(codes::RUST_RESULT, span, "a fallible Rust export declares both its value and error types")
            .help("write `Result<T, E>` with a named error type that implements `rexc::ErrorCodes`")
    };
    let PathArguments::AngleBracketed(arguments) = &last.arguments else { return Err(bad_result(ty.span())) };
    let args: Vec<_> = arguments.args.iter().collect();
    let [GenericArgument::Type(value), GenericArgument::Type(Type::Path(error))] = args.as_slice() else {
        return Err(bad_result(arguments.span()));
    };
    if path.qself.is_some()
        || error.qself.is_some()
        || error.path.segments.iter().any(|segment| !matches!(segment.arguments, PathArguments::None))
    {
        return Err(bad_result(error.span()));
    }
    Ok((value_type(value, false)?, Some(value.clone()), Some(error.clone())))
}

fn value_type(ty: &Type, parameter: bool) -> Result<TypeRef> {
    if matches!(ty, Type::ImplTrait(_)) {
        return Err(Diagnostic::new(codes::RUST_FUNCTION, ty.span(), "a Rust export cannot use `impl Trait`")
            .help("write a concrete parameter or result type"));
    }
    let position = if parameter { Position::RustParameter } else { Position::Result };
    let normalized = normalize_handle_types(ty)?;
    let value = type_ref(&normalized, position)?;
    if value.any(&|ty| matches!(ty, TypeRef::Buffer | TypeRef::SharedRef | TypeRef::Activity | TypeRef::Closure { .. }))
    {
        return Err(Diagnostic::new(codes::NO_FORM, ty.span(), "this type cannot cross a Rust module export")
            .help("use a scalar, string, byte array, list, map, optional, record, enum or union"));
    }
    Ok(value)
}

/// Normalizes object and listener handles to their named JavaScript type.
/// The declaration retains the original Rust type for ownership and placement checks.
fn normalize_handle_types(ty: &Type) -> Result<Type> {
    let mut normalized = ty.clone();
    match &mut normalized {
        Type::Reference(reference) => *reference.elem = normalize_handle_types(&reference.elem)?,
        Type::Slice(slice) => *slice.elem = normalize_handle_types(&slice.elem)?,
        Type::Path(path) => {
            let last = path.path.segments.last_mut().unwrap();
            let handle = last.ident == "Arc" || last.ident == "Box";
            let is_box = last.ident == "Box";
            if let PathArguments::AngleBracketed(args) = &mut last.arguments {
                if handle {
                    if let Some(GenericArgument::Type(inner)) = args.args.first().filter(|_| args.args.len() == 1) {
                        match inner {
                            Type::TraitObject(object) if object.bounds.len() == 1 => {
                                if let Some(syn::TypeParamBound::Trait(bound)) = object.bounds.first() {
                                    let path = &bound.path;
                                    return Ok(syn::parse_quote_spanned!(ty.span()=> #path));
                                }
                            }
                            Type::Path(_) if !is_box => return Ok(inner.clone()),
                            _ => {}
                        }
                    }
                    return Err(Diagnostic::new(codes::NO_FORM, ty.span(), "invalid Rust export handle")
                        .help("use Arc<Object> or Box<dyn Listener> or Arc<dyn Listener>"));
                }
                for arg in &mut args.args {
                    if let GenericArgument::Type(inner) = arg {
                        *inner = normalize_handle_types(inner)?;
                    }
                }
            }
        }
        _ => {}
    }
    Ok(normalized)
}
