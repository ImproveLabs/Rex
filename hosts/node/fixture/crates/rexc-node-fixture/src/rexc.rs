/// A shape's kind.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, rexc::Enum)]
pub enum Kind {
    Circle,
    Square,
}
#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Shape {
    pub name: String,
    pub kind: Kind,
    pub origin: Point,
    pub corners: Vec<Point>,
    pub label: Option<String>,
    pub weight: f32,
    pub id: i64,
    pub tags: Vec<String>,
    pub attributes: std::collections::HashMap<String, i64>,
    pub payload: Vec<u8>,
    pub created: rexc::Date,
    pub link: Option<rexc::Url>,
}

#[derive(Debug, Clone, PartialEq, rexc::Record)]
pub struct Tick {
    pub index: i64,
    pub label: String,
}

#[rexc::module(swift = "Everything")]
pub trait Everything {
    fn add(&self, a: i64, b: i64) -> i64;
    fn noop(&self);
    fn negate(&self, value: i8) -> i8;
    fn wide(&self, value: i64) -> i64;
    fn unsigned_max(&self) -> u64;
    fn is_positive(&self, value: f64) -> bool;
    fn half(&self, value: f32) -> f32;
    fn flip(&self, value: bool) -> bool;
    /// Eight scalar arguments of eight types (the most a member takes), more than fit in registers with the instance.
    fn mix(&self, a: i8, b: u8, c: i16, d: u16, e: i32, f: u32, i: f32, j: f64) -> f64;
    fn big(&self) -> i64;
    fn increment(&self) -> i64;
    fn echo(&self, text: &str) -> String;
    fn reversed(&self, data: &[u8]) -> Vec<u8>;
    fn child(&self, url: &rexc::Url, name: &str) -> rexc::Url;
    fn later(&self, date: rexc::Date, seconds: f64) -> rexc::Date;
    fn maybe(&self, value: Option<i64>) -> Option<i64>;
    fn sorted(&self, values: &[i64]) -> Vec<i64>;
    fn unique(&self, values: &[String]) -> Vec<String>;
    fn counts(&self, words: &[String]) -> std::collections::HashMap<String, i64>;
    fn nested(
        &self,
        value: &std::collections::HashMap<String, Vec<Option<Kind>>>,
    ) -> std::collections::HashMap<String, Vec<Option<Kind>>>;
    fn round_trip(&self, shape: &Shape) -> Shape;
    fn kind(&self, raw: &str) -> Option<Kind>;
    fn big_int64(&self) -> i64;
    fn optional_tail(&self, first: &str, second: Option<&str>, third: Option<i64>) -> String;
    fn fail(&self, code: &str, message: &str) -> String;
    fn fail_typed(&self) -> i64;
    fn fail_plain(&self);
    async fn delay(&self, ms: i64) -> i64;
    async fn async_echo(&self, text: &str) -> String;
    async fn async_noop(&self);
    async fn async_fail(&self, code: &str) -> String;
    async fn wait_for_cancel(&self) -> bool;
    async fn on_main(&self) -> bool;
    fn emit_ticks(&self, count: i64, from_background: bool);
    fn ping(&self);
    #[rexc(get)]
    fn version(&self) -> String;
    #[rexc(get)]
    fn counter(&self) -> i64;
    #[rexc(get)]
    fn cancellations(&self) -> i64;
    #[rexc(get)]
    fn hooks(&self) -> Vec<String>;
    #[rexc(event, observed)]
    fn tick(payload: Tick);
    /// Sent by `ping`.
    #[rexc(event, observed)]
    fn pinged();
}

#[rexc::module(swift = "CounterModule")]
pub trait Counter {
    fn increment(&self, step: i64) -> i64;
    #[rexc(get)]
    fn current(&self) -> i64;
}
