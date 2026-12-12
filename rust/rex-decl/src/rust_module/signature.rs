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
            .help("write `Result<T, E>` with a named error type that implements `rex::ErrorCodes`")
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
    let value = type_ref(ty, position)?;
    if value.any(&|ty| matches!(ty, TypeRef::Buffer | TypeRef::SharedRef | TypeRef::Activity | TypeRef::Closure { .. }))
    {
        return Err(Diagnostic::new(codes::NO_FORM, ty.span(), "this type cannot cross a Rust module export")
            .help("use a scalar, string, byte array, list, map, optional, record, enum or union"));
    }
    Ok(value)
}
