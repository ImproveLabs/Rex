//! One reading of the declarations Rex takes from Rust (REX.md): `#[rex::module]` traits and the types with a Rex
//! derive. The macros and `rex-codegen` read declarations through this crate and nowhere else, so a declaration
//! cannot mean one thing to `rustc` and another to the generator. It also holds what both derive from a declaration:
//! the canonical text and fingerprint of every member ([`canonical`]) and its Android transport ([`transport`]).
//! Every error points at the declaration it is about and has a code ([`codes`]).

pub mod canonical;
pub mod codes;
mod conditional;
mod declarations;
mod diagnostic;
mod module;
pub mod names;
mod source_file;
pub mod transport;
mod ty;
mod types;

pub(crate) use conditional::conditional_contains;
pub use conditional::{conditional, conditional_attribute, test_only};
pub use declarations::{ConditionalType, Declarations, TypeImports};
pub use diagnostic::{Diagnostic, Result};
pub use module::{
    read_args, read_module, Arg, Classes, Member, MemberKind, ModuleDecl, Only, Parameter, TypeRef, MAX_ARGUMENTS,
};
pub use source_file::{read_file, read_source};
pub use ty::Ty;
pub use types::{
    derived, doc_text, docs_of, quote_type, read_type, read_types, shape, CaseStyle, Derive, RustType, Shape, UnionCase,
};
