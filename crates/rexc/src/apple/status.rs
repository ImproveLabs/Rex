use crate::codec::{Decode, Reader};
use crate::{Error, ErrorKind};

pub const REXC_OK: i32 = 0;
pub const REXC_ERROR: i32 = 1;
pub const REXC_CANCELLED: i32 = 2;
pub const REXC_DECODE_ERROR: i32 = 3;

/// The error a failed call wrote: its code and message, and the kind its status says.
pub(super) fn error_from_status(status: i32, bytes: &[u8]) -> Error {
    let mut reader = Reader::new(bytes);
    let code = String::decode(&mut reader).unwrap_or_else(|_| "ERR_UNKNOWN".into());
    let message = String::decode(&mut reader).unwrap_or_default();
    let fields = reader.bytes(reader.remaining()).unwrap_or_default().to_vec();
    let mut error = Error::new(code, message).with_fields(fields);
    match status {
        REXC_CANCELLED => error.kind = ErrorKind::Cancelled,
        REXC_DECODE_ERROR => error.kind = ErrorKind::Decode,
        _ => {}
    }
    error
}
