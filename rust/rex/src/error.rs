// MARK: - Errors

/// A failure of a call: the code that JavaScript would see on the same error (a Swift `CodedError`'s or a Kotlin
/// `CodedException`'s code, else the error's type name) and its message, or one of Rex's own codes
/// (`ERR_REX_DRIFT`, `ERR_REX_DECODE`, ...), which [`Error::kind`] names.
#[derive(Clone, PartialEq, Eq)]
pub struct Error {
    pub kind: ErrorKind,
    pub code: String,
    pub message: String,
    fields: Vec<u8>,
}

/// What kind of failure an [`Error`] is. A module's own errors are `Thrown`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ErrorKind {
    /// The module threw (or a Rust closure returned an error).
    Thrown,
    /// `ERR_REX_CANCELLED` (Kotlin also `ERR_CANCELED`): the call was cancelled.
    Cancelled,
    /// `ERR_REX_DECODE`: a value didn't decode, so the bindings and the module disagree about it.
    Decode,
    /// `ERR_REX_DRIFT` (and `ERR_REX_NO_MEMBER`): the module is not the one the bindings were generated from;
    /// regenerate them.
    Drift,
    /// `ERR_REX_CLOSURE_DROPPED`: the module called a closure whose Rust owner dropped it.
    ClosureDropped,
    /// `ERR_REX_PANIC`: a Rust closure panicked.
    Panic,
    /// `ERR_ACTIVITY_GONE` (Android only): the [`ActivityId`](crate::ActivityId) named an activity that has been
    /// destroyed.
    ActivityGone,
}

impl Error {
    /// An error with a code; its kind follows from the code.
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Error {
        let code = code.into();
        Self::with_kind(kind_of(&code), code, message)
    }

    pub fn with_kind(kind: ErrorKind, code: impl Into<String>, message: impl Into<String>) -> Error {
        Error { kind, code: code.into(), message: message.into(), fields: Vec::new() }
    }

    #[doc(hidden)]
    pub fn with_fields(mut self, fields: Vec<u8>) -> Self {
        self.fields = fields;
        self
    }

    #[doc(hidden)]
    pub fn fields(&self) -> &[u8] {
        &self.fields
    }

    /// What an [`AsyncClosure`](crate::AsyncClosure)'s future returns to give up: the module's call waiting on it is
    /// cancelled.
    pub fn cancelled(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Cancelled, "ERR_REX_CANCELLED", message)
    }

    pub fn kind(&self) -> ErrorKind {
        self.kind
    }

    pub(crate) fn decode(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Decode, "ERR_REX_DECODE", message)
    }

    #[allow(dead_code)]
    pub(crate) fn drift(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Drift, "ERR_REX_DRIFT", message)
    }
}

fn kind_of(code: &str) -> ErrorKind {
    match code {
        "ERR_REX_CANCELLED" | "ERR_CANCELED" | "ERR_CANCELLED" => ErrorKind::Cancelled,
        "ERR_REX_DECODE" => ErrorKind::Decode,
        "ERR_REX_DRIFT" | "ERR_REX_NO_MEMBER" => ErrorKind::Drift,
        "ERR_REX_CLOSURE_DROPPED" => ErrorKind::ClosureDropped,
        "ERR_REX_PANIC" => ErrorKind::Panic,
        "ERR_ACTIVITY_GONE" => ErrorKind::ActivityGone,
        _ => ErrorKind::Thrown,
    }
}

impl std::fmt::Debug for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

/// A view that failed (`ERR_REX_BUFFER_CLOSED`, `ERR_REX_LAYOUT_DRIFT`, ...) as a member's error, so code that returns
/// `rex::Result`, a mock's member among it, makes a view with `?`.
impl From<rex_buffer::Error> for Error {
    fn from(error: rex_buffer::Error) -> Error {
        Error::new(error.code, error.message)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

pub(crate) fn panic_message(payload: &(dyn std::any::Any + Send)) -> String {
    payload
        .downcast_ref::<&str>()
        .map(|s| s.to_string())
        .or_else(|| payload.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "a Rust closure panicked".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_kind_follows_the_code() {
        assert_eq!(Error::new("ERR_REX_DRIFT", "x").kind(), ErrorKind::Drift);
        assert_eq!(Error::new("ERR_CANCELED", "x").kind(), ErrorKind::Cancelled);
        assert_eq!(Error::new("ERR_ACTIVITY_GONE", "x").kind(), ErrorKind::ActivityGone);
        assert_eq!(Error::new("ERR_CLIPBOARD_EMPTY", "x").kind(), ErrorKind::Thrown);
        assert_eq!(format!("{:?}", Error::new("E", "m")), "E: m");
    }
}
