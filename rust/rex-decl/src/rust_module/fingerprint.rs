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
    let prefix = if function.is_getter {
        "get "
    } else if function.is_async {
        "async "
    } else {
        ""
    };
    let mut text = format!("{prefix}{}({})->{returns}", function.js_name, parameters.join(","));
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

/// Mixes each transitively reachable object's base impl fingerprint and listener's signature fingerprint
/// into the module's base fingerprint, once per Rust declaration name, sorted by that name.
pub fn extend_rust_fingerprint(base: u64, dependencies: &[(&str, u64)]) -> u64 {
    if dependencies.is_empty() {
        return base;
    }
    let mut dependencies = dependencies.to_vec();
    dependencies.sort_unstable();
    dependencies.dedup();
    let mut text = format!("{base:016x}");
    for (name, fingerprint) in dependencies {
        text.push_str(&format!(";{name}:{fingerprint:016x}"));
    }
    fingerprint_bits(&text)
}

pub fn rust_listener_fingerprint(listener: &super::ListenerDecl) -> u64 {
    let mut functions: Vec<_> = listener.functions.iter().map(rust_function_text).collect();
    functions.sort_unstable();
    fingerprint_bits(&format!("listener {}{{{}}}", listener.name, functions.join(";")))
}
