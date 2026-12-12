use proc_macro2::TokenStream;
use quote::quote;
use syn::{Data, DeriveInput, GenericArgument, PathArguments, Type};

fn visit(ty: &Type) -> TokenStream {
    match ty {
        Type::Reference(r) => visit(&r.elem),
        Type::Slice(s) => visit(&s.elem),
        Type::TraitObject(_) => quote!(deps.visit::<#ty>();),
        Type::Path(p) => {
            let part = p.path.segments.last().unwrap();
            if let PathArguments::AngleBracketed(args) = &part.arguments {
                return args
                    .args
                    .iter()
                    .filter_map(|arg| match arg {
                        GenericArgument::Type(t) => Some(visit(t)),
                        _ => None,
                    })
                    .collect();
            }
            match part.ident.to_string().as_str() {
                "u8" | "u16" | "u32" | "u64" | "i8" | "i16" | "i32" | "i64" | "bool" | "f32" | "f64" | "str"
                | "String" | "Url" | "Date" => quote!(),
                _ => quote!(deps.visit::<#ty>();),
            }
        }
        _ => quote!(),
    }
}
pub fn functions(fns: &[rex_decl::RustFunction]) -> TokenStream {
    fns.iter().flat_map(|f| f.parameters.iter().map(|p| &p.rust_ty).chain(f.return_ty.iter())).map(visit).collect()
}
pub fn value(input: &DeriveInput) -> TokenStream {
    let name = &input.ident;
    let body: TokenStream = match &input.data {
        Data::Struct(s) => s.fields.iter().map(|f| visit(&f.ty)).collect(),
        Data::Enum(e) => e.variants.iter().flat_map(|v| v.fields.iter()).map(|f| visit(&f.ty)).collect(),
        _ => quote!(),
    };
    quote!(impl ::rex::js::Visit for #name{fn visit(deps:&mut ::rex::js::Dependencies){#body}})
}
