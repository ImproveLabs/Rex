//! Writes a crate's `generated/` folder from its Rust declarations (REX.md sections 6 and 7): each module's Kotlin and
//! Swift Spec, the Kotlin, Swift and TypeScript of its records, enums and unions, the Kotlin closure interfaces, each
//! module's TypeScript, the registration files that list the crate's modules, and `rex.json`, the model for tools. [`project`] reads the crate the way
//! `cargo metadata` describes it and writes or checks the files; `rex-decl` parses the declarations, as the macros do.

pub mod project;
mod rex_json;
pub mod spec;

mod rust_types;
mod typescript;
use rust_types::RustTypes;

/// A whole-crate error in rustc's form, as a declaration's error is printed (REX.md section 8):
/// `` error[CODE]: `place`: message ``, then `   = help: ...`.
pub(crate) fn coded(code: &str, place: &str, message: impl std::fmt::Display, help: impl std::fmt::Display) -> String {
    format!("error[{code}]: `{place}`: {message}\n   = help: {help}")
}
