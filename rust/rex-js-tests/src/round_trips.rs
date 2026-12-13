#[derive(rex::Record)]
pub struct Numbers {
    pub flag: bool,
    pub signed_byte: i8,
    pub short: i16,
    pub integer: i32,
    pub long: i64,
    pub byte: u8,
    pub word: u16,
    pub count: u32,
    pub big: u64,
    pub single: f32,
    pub double: f64,
}

#[derive(rex::Enum)]
pub enum Mode {
    FastForward,
    Stop,
}

#[derive(rex::Record)]
pub struct Progress {
    pub done: u32,
    pub total: u32,
}

#[derive(rex::Union)]
pub enum Status {
    Idle,
    Running(Progress),
    Failed { error_message: String },
}

#[derive(rex::Union)]
#[rex(tag = "kind")]
pub enum Detail {
    Empty,
    Value { r#type: String, state: Status },
}

#[derive(rex::Record)]
pub struct Entry {
    pub item_name: String,
    pub enabled: Option<bool>,
    pub detail: Detail,
    pub note: Option<String>,
}

#[derive(rex::ErrorCodes)]
pub enum Failure {
    /// The source is missing.
    #[rex(code = "ERR_MISSING")]
    Missing,
    #[rex(code = "ERR_DENIED", message = "Access denied")]
    Denied,
}

pub struct RoundTrips;

pub(crate) fn checked(value: i32) -> Result<i32, Failure> {
    match value {
        0 => Err(Failure::Missing),
        -1 => Err(Failure::Denied),
        _ => Ok(value + 1),
    }
}
