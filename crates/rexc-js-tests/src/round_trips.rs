#[derive(rexc::Record)]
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

#[derive(rexc::Enum)]
pub enum Mode {
    FastForward,
    Stop,
}

#[derive(rexc::Record)]
pub struct Progress {
    pub done: u32,
    pub total: u32,
}

#[derive(rexc::Union)]
pub enum Status {
    Idle,
    Running(Progress),
    Failed { error_message: String },
}

#[derive(rexc::Union)]
#[rexc(tag = "kind")]
pub enum Detail {
    Empty,
    Value { r#type: String, state: Status },
}

#[derive(rexc::Record)]
pub struct Entry {
    pub item_name: String,
    pub enabled: Option<bool>,
    pub detail: Detail,
    pub note: Option<String>,
}

#[derive(rexc::ErrorCodes)]
pub enum Failure {
    /// The source {path} is missing.
    #[rexc(code = "ERR_MISSING")]
    Missing { path: String, progress: Option<Progress> },
    #[rexc(code = "ERR_DENIED", message = "Access denied")]
    Denied,
    #[rexc(code = "ERR_FAILED")]
    Failed { message: String, retry_after_ms: u32 },
}

pub struct RoundTrips;

pub(crate) fn checked(value: i32) -> Result<i32, Failure> {
    match value {
        0 => Err(Failure::Missing { path: "café.txt".into(), progress: Some(Progress { done: 1, total: 3 }) }),
        -1 => Err(Failure::Denied),
        _ => Ok(value + 1),
    }
}
