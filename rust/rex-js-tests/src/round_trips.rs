use std::collections::HashMap;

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
    /// The source {path} is missing.
    #[rex(code = "ERR_MISSING")]
    Missing { path: String, progress: Option<Progress> },
    #[rex(code = "ERR_DENIED", message = "Access denied")]
    Denied,
    #[rex(code = "ERR_FAILED")]
    Failed { message: String, retry_after_ms: u32 },
}

pub struct RoundTrips;

#[rex::module(name = "Check")]
impl RoundTrips {
    pub fn numbers(values: Numbers) -> Numbers {
        values
    }
    pub fn bytes(data: &[u8]) -> Vec<u8> {
        data.to_owned()
    }
    pub fn lists(input: &[Vec<bool>]) -> Vec<Vec<bool>> {
        input.to_owned()
    }
    pub fn text(input: &str) -> String {
        input.to_owned()
    }
    pub fn map(input: HashMap<String, Option<Vec<i32>>>) -> HashMap<String, Option<Vec<i32>>> {
        input
    }
    pub fn mode(input: Mode) -> Mode {
        input
    }
    pub fn status(input: Status) -> Status {
        input
    }
    pub fn nested(items: Vec<Vec<Entry>>) -> Vec<Vec<Entry>> {
        items
    }
    pub fn optional(input: Option<&str>) -> Option<String> {
        input.map(str::to_owned)
    }
    pub fn count(input: Option<&[u8]>) -> Option<u32> {
        input.map(|s| s.len() as u32)
    }
    pub fn progress(input: Option<&Progress>) -> Option<u32> {
        input.map(|v| v.done)
    }
    pub fn remaining(input: &Progress) -> u32 {
        input.total - input.done
    }
    pub fn url(input: rex::Url) -> rex::Url {
        input
    }
    pub fn date(input: rex::Date) -> rex::Date {
        input
    }
    pub fn integer(input_value: i64) -> i64 {
        input_value
    }
    pub fn unsigned(input: u64) -> u64 {
        input
    }
    pub fn byte(input: u8) -> u8 {
        input
    }
    pub fn select(flag: bool, x: f64, y: f64) -> f64 {
        if flag {
            x
        } else {
            y
        }
    }
    pub fn checked(value: i32) -> Result<i32, Failure> {
        match value {
            0 => Err(Failure::Missing { path: "café.txt".into(), progress: Some(Progress { done: 1, total: 3 }) }),
            -1 => Err(Failure::Denied),
            _ => Ok(Self::helper(value)),
        }
    }
    pub async fn check_later() -> Result<(), Failure> {
        Err(Failure::Failed { message: "Try again".into(), retry_after_ms: 50 })
    }
    pub fn crash() {
        panic!("fixture panic")
    }
    fn helper(value: i32) -> i32 {
        value + 1
    }
}
