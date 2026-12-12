use std::sync::atomic::{AtomicU32, Ordering};

#[derive(rex::Record)]
pub struct Inner {
    pub score: f64,
    pub note: String,
}

#[derive(rex::Record)]
pub struct Row {
    pub x: f64,
    pub active: bool,
    pub name: String,
    pub rank: i32,
    pub amount: f64,
    pub detail: Inner,
}

#[derive(rex::Union)]
pub enum State {
    Idle,
    Running { done: u32, total: u32 },
    Failed { reason: String },
}

#[derive(rex::Record)]
pub struct Options {
    pub name: Option<String>,
    pub rank: Option<i32>,
    pub active: Option<bool>,
}

pub struct Bench;

#[rex::module]
impl Bench {
    #[inline(never)]
    pub fn noop() {
        std::hint::black_box(());
    }
    #[inline(never)]
    pub fn add(a: f64, b: f64) -> f64 {
        a + b
    }
    #[inline(never)]
    pub fn greet(mut text: String) -> String {
        text.push('!');
        text
    }
    #[inline(never)]
    pub fn echo(row: Row) -> Row {
        std::hint::black_box(row)
    }
    #[inline(never)]
    pub fn rows(values: Vec<Row>) -> Vec<Row> {
        std::hint::black_box(values)
    }
    #[inline(never)]
    pub fn state(value: State) -> State {
        std::hint::black_box(value)
    }
    #[inline(never)]
    pub fn options(value: Options) -> Options {
        std::hint::black_box(value)
    }
    #[inline(never)]
    pub fn sum(values: Vec<f64>) -> f64 {
        values.into_iter().sum()
    }
    #[inline(never)]
    pub fn increment() -> u32 {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        COUNT.fetch_add(1, Ordering::Relaxed) + 1
    }
}
