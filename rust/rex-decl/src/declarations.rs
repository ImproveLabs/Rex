use std::collections::BTreeMap;

use crate::{Diagnostic, ModuleDecl, RustType};

/// A direct Rust import from an external crate, by the imported type name.
pub type TypeImports = BTreeMap<String, String>;

/// What Rust source declares: its types, their doc comments, and its modules.
#[derive(Clone, Default)]
pub struct Declarations {
    pub types: Vec<RustType>,
    /// Doc comments by [`docs_of`](crate::docs_of)'s keys.
    pub docs: BTreeMap<String, String>,
    pub modules: Vec<ModuleDecl>,
    pub type_imports: BTreeMap<String, TypeImports>,
    pub module_imports: BTreeMap<String, TypeImports>,
    /// Types under a cfg gate, which are errors only when a member reaches them.
    pub conditional_types: BTreeMap<String, ConditionalType>,
}

#[derive(Clone)]
pub struct ConditionalType {
    pub diagnostic: Diagnostic,
    pub file: Option<String>,
}

impl Declarations {
    /// Adds another file's declarations.
    pub fn extend(&mut self, other: Declarations) {
        self.types.extend(other.types);
        self.docs.extend(other.docs);
        self.modules.extend(other.modules);
        self.type_imports.extend(other.type_imports);
        self.module_imports.extend(other.module_imports);
        self.conditional_types.extend(other.conditional_types);
    }

    /// The declared type named `name`.
    pub fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }
}
