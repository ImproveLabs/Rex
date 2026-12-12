use proc_macro2::Span;
use std::fmt;

/// What is wrong with a declaration, and where: the macro reports it at the span, rex-codegen as `file:line:column`.
#[derive(Clone, Debug)]
pub struct Diagnostic {
    pub message: String,
    pub span: Span,
}

impl Diagnostic {
    pub fn new(span: Span, message: impl Into<String>) -> Self {
        Diagnostic { message: message.into(), span }
    }

    /// The 1-based line and column the declaration starts at (outside a macro; inside one, the macro's own span).
    pub fn line_column(&self) -> (usize, usize) {
        let start = self.span.start();
        (start.line, start.column + 1)
    }

    /// `file:line:column: message`, as a compiler names a place.
    pub fn in_file(&self, file: &str) -> String {
        let (line, column) = self.line_column();
        format!("{file}:{line}:{column}: {}", self.message)
    }

    /// The error a macro returns, pointing at the declaration.
    pub fn to_syn(&self) -> syn::Error {
        syn::Error::new(self.span, &self.message)
    }
}

/// `line:column: message`.
impl fmt::Display for Diagnostic {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let (line, column) = self.line_column();
        write!(f, "{line}:{column}: {}", self.message)
    }
}

impl From<syn::Error> for Diagnostic {
    fn from(error: syn::Error) -> Self {
        Diagnostic::new(error.span(), error.to_string())
    }
}

pub type Result<T> = std::result::Result<T, Diagnostic>;
