use std::collections::BTreeMap;

use crate::{ModuleDecl, RustType};

/// A direct Rust import from an external crate, by the imported type name.
pub type TypeImports = BTreeMap<String, String>;

/// What Rust source declares: its types, their doc comments, and its modules.
#[derive(Default)]
pub struct Declarations {
    pub types: Vec<RustType>,
    /// Doc comments by [`docs_of`](crate::docs_of)'s keys.
    pub docs: BTreeMap<String, String>,
    pub modules: Vec<ModuleDecl>,
    pub type_imports: BTreeMap<String, TypeImports>,
    pub module_imports: BTreeMap<String, TypeImports>,
}

impl Declarations {
    /// Adds another file's declarations.
    pub fn extend(&mut self, other: Declarations) {
        self.types.extend(other.types);
        self.docs.extend(other.docs);
        self.modules.extend(other.modules);
        self.type_imports.extend(other.type_imports);
        self.module_imports.extend(other.module_imports);
    }

    /// The declared type named `name`.
    pub fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }
}
