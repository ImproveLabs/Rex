/// The stable code and human-readable message carried by a declared module error.
pub trait ErrorCodes {
    fn code(&self) -> &'static str;
    fn message(&self) -> &str;

    fn into_error(self) -> crate::Error
    where
        Self: Sized,
    {
        crate::Error::new(self.code(), self.message())
    }
}
