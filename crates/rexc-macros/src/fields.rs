use syn::{Data, DeriveInput, Field, Ident};

pub fn fields(input: &DeriveInput) -> Vec<(Option<&Ident>, &Field)> {
    match &input.data {
        Data::Struct(s) => s.fields.iter().map(|f| (None, f)).collect(),
        Data::Enum(e) => e.variants.iter().flat_map(|v| v.fields.iter().map(|f| (Some(&v.ident), f))).collect(),
        _ => unreachable!("checked by read_type"),
    }
}

// A recursive field relies on the impl being derived. Requiring that
// impl as a precondition of itself would make trait resolution loop.
pub fn recursive(ty: &syn::Type, name: &syn::Ident) -> bool {
    let syn::Type::Path(path) = ty else { return false };
    let segment = path.path.segments.last().unwrap();
    if segment.ident == *name || segment.ident == "Self" {
        return true;
    }
    let syn::PathArguments::AngleBracketed(args) = &segment.arguments else { return false };
    args.args.iter().any(|a| matches!(a, syn::GenericArgument::Type(t) if recursive(t, name)))
}
