use crate::canonical::{fingerprint_bits, type_text};

use super::{RustFunction, RustModuleDecl};

/// Canonical signature, including JavaScript parameter names and the declared error type.
pub fn rust_function_text(function: &RustFunction) -> String {
    let parameters: Vec<_> = function
        .parameters
        .iter()
        .map(|parameter| format!("{}:{}", parameter.js_name, type_text(&parameter.ty, &|_| None)))
        .collect();
    let returns = type_text(&function.returns, &|_| None);
    let mut text = format!("{}({})->{returns}", function.js_name, parameters.join(","));
    if let Some(error) = &function.error {
        text.push_str(" throws ");
        text.push_str(&error.path.segments.last().unwrap().ident.to_string());
    }
    text
}

/// Canonical public signatures in name order. A compiled impl and the source generator have the same inputs.
pub fn rust_module_text(module: &RustModuleDecl) -> String {
    let mut functions: Vec<_> = module.functions.iter().map(rust_function_text).collect();
    functions.sort_unstable();
    format!("rust {}{{{}}}", module.js_name, functions.join(";"))
}

/// The same FNV-1a fingerprint the descriptor stores and the generator prints as hexadecimal.
pub fn rust_module_fingerprint(module: &RustModuleDecl) -> u64 {
    fingerprint_bits(&rust_module_text(module))
}
