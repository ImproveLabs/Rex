use crate::coded;
use crate::RustTypes;
use rexc_decl::{Declarations, RustType};

use super::types::names;

/// REXC0210: a member JavaScript calls must not reach a union JavaScript cannot tell the cases of apart.
/// The union `name` reaches (itself included) that JavaScript cannot tell the cases of apart, and why.
pub(crate) fn javascript_ambiguity_of(types: &RustTypes, name: &str) -> Option<(String, String)> {
    ambiguous(types, name, &mut Vec::new())
}

fn ambiguous(types: &RustTypes, name: &str, open: &mut Vec<String>) -> Option<(String, String)> {
    if open.iter().any(|n| n == name) {
        return None;
    }
    let ty = types.types.iter().find(|t| t.name() == name)?;
    open.push(name.to_string());
    let mut inner = Vec::new();
    let found = match ty {
        RustType::Union { cases, .. } => match types.javascript_ambiguity(cases) {
            Some(reason) => Some((name.to_string(), reason)),
            None => {
                cases.iter().flat_map(|c| &c.values).for_each(|(_, s)| s.names(&mut inner));
                None
            }
        },
        RustType::Record { fields, .. } => {
            fields.iter().for_each(|(_, s)| s.names(&mut inner));
            None
        }
        RustType::Enum { .. } => None,
    };
    let found = found.or_else(|| inner.iter().find_map(|n| ambiguous(types, n, open)));
    open.pop();
    found
}

pub(super) fn check_javascript_unions(declarations: &Declarations, types: &RustTypes) -> Result<(), String> {
    for module in declarations.modules.iter().filter(|m| m.audience != rexc_decl::Audience::Rs) {
        for member in module.members.iter().filter(|m| m.exported_to_javascript(module)) {
            let mut named = Vec::new();
            member.parameters.iter().for_each(|p| names(&p.ty, &mut named));
            names(&member.returns, &mut named);
            if let Some((union, reason)) = named.iter().find_map(|n| javascript_ambiguity_of(types, n)) {
                return Err(coded(
                    rexc_decl::codes::JAVASCRIPT_UNION,
                    &format!("{}::{}", module.name, member.name),
                    format!(
                        "it reaches the union `{union}`, which JavaScript cannot tell the cases of apart ({reason})"
                    ),
                    "mark the member `#[rexc(rs)]`, or give the cases values JavaScript tells apart",
                ));
            }
        }
    }
    Ok(())
}
