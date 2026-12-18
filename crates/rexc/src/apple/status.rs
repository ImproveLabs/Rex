use crate::codec::{Decode, Reader};
use crate::{Error, ErrorKind};

pub const REX_OK: i32 = 0;
pub const REX_ERROR: i32 = 1;
pub const REX_CANCELLED: i32 = 2;
pub const REX_DECODE_ERROR: i32 = 3;

/// The error a failed call wrote: its code and message, and the kind its status says.
pub(super) fn error_from_status(status: i32, bytes: &[u8]) -> Error {
    let mut reader = Reader::new(bytes);
    let code = String::decode(&mut reader).unwrap_or_else(|_| "ERR_UNKNOWN".into());
    let message = String::decode(&mut reader).unwrap_or_default();
    let fields = reader.bytes(reader.remaining()).unwrap_or_default().to_vec();
    let mut error = Error::new(code, message).with_fields(fields);
    match status {
        REX_CANCELLED => error.kind = ErrorKind::Cancelled,
        REX_DECODE_ERROR => error.kind = ErrorKind::Decode,
        _ => {}
    }
    error
}
