//! The attributes of what the generated link crate calls: `#[rexc::service]`, `#[rexc::provide]` and `#[rexc::start]`.
//! Only the full path counts: a bare `#[service]` or `#[start]` could be any crate's attribute.

/// Which of the link crate's attributes a path is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkedAttribute {
    Service,
    Provide,
    Start,
}

impl LinkedAttribute {
    pub fn name(self) -> &'static str {
        match self {
            LinkedAttribute::Service => "service",
            LinkedAttribute::Provide => "provide",
            LinkedAttribute::Start => "start",
        }
    }
}

/// `rexc::service`, `rexc::provide` or `rexc::start`, when `meta` is one of them.
pub fn is_linked_attribute(meta: &syn::Meta) -> Option<LinkedAttribute> {
    let segments: Vec<String> = meta.path().segments.iter().map(|s| s.ident.to_string()).collect();
    match segments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["rexc", "service"] => Some(LinkedAttribute::Service),
        ["rexc", "provide"] => Some(LinkedAttribute::Provide),
        ["rexc", "start"] => Some(LinkedAttribute::Start),
        _ => None,
    }
}
