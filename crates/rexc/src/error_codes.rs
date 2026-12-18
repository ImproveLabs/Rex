use std::borrow::Cow;

/// The stable code and human-readable message carried by a declared module error.
///
/// A message template can refer only to fields of that variant.
///
/// ```compile_fail
/// #[derive(rexc::ErrorCodes)]
/// enum OpenError {
///     /// The file {file} does not exist.
///     #[rexc(code = "ERR_MISSING")]
///     Missing { path: String },
/// }
/// ```
///
/// A field must have a bridge representation when the error is used across a bridge.
///
/// ```compile_fail,E0277
/// use rexc::ErrorCodes;
/// struct Handle;
/// #[derive(rexc::ErrorCodes)]
/// enum OpenError {
///     #[rexc(code = "ERR_HANDLE")]
///     Closed { handle: Handle },
/// }
/// let error = OpenError::Closed { handle: Handle }.into_error();
/// ```
pub trait ErrorCodes {
    fn code(&self) -> &'static str;
    fn message(&self) -> Cow<'_, str>;

    fn into_error(self) -> crate::Error
    where
        Self: Sized,
    {
        crate::Error::new(self.code(), self.message())
    }
}
