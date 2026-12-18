use std::fmt;

/// A failure with a code, the same on every side.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error {
    pub code: String,
    pub message: String,
}

impl Error {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Error { code: code.to_string(), message: message.into() }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

pub const ERR_CLOSED: &str = "ERR_REXC_BUFFER_CLOSED";
pub const ERR_LAYOUT_DRIFT: &str = "ERR_REXC_LAYOUT_DRIFT";
pub const ERR_TOO_SMALL: &str = "ERR_REXC_BUFFER_TOO_SMALL";
pub const ERR_MISALIGNED: &str = "ERR_REXC_BUFFER_MISALIGNED";
pub const ERR_RANGE: &str = "ERR_REXC_BUFFER_RANGE";
