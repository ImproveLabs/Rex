//! Walk compiled Rust types once per descriptor to match rex-decl's extend_rust_fingerprint.
use std::any::TypeId;
use std::collections::{BTreeSet, HashSet};

#[derive(Default)]
pub struct Dependencies {
    visited: HashSet<TypeId>,
    entries: BTreeSet<(&'static str, u64)>,
}
impl Dependencies {
    pub fn visit<T: Visit + ?Sized + 'static>(&mut self) {
        if self.visited.insert(TypeId::of::<T>()) {
            T::visit(self);
        }
    }
    pub fn add(&mut self, name: &'static str, hash: u64) {
        self.entries.insert((name, hash));
    }
    pub fn finish(self, base: u64) -> u64 {
        if self.entries.is_empty() {
            return base;
        }
        use std::fmt::Write;
        let mut text = format!("{base:016x}");
        for (name, hash) in self.entries {
            let _ = write!(&mut text, ";{name}:{hash:016x}");
        }
        crate::wire::fingerprint(&text)
    }
}

pub trait Visit {
    fn visit(deps: &mut Dependencies);
}
