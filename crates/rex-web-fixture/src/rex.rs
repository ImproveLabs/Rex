use std::sync::Arc;

pub struct WebRust;

#[rex::constant(typescript)]
pub const WEB_FIXTURE_VERSION: i32 = 7;

#[derive(rex::Record)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

#[derive(rex::Enum)]
pub enum Axis {
    Horizontal,
    Vertical,
}

#[derive(rex::Union)]
pub enum Step {
    Idle,
    By { delta: i32 },
}

/// Counter object exercised through web `Symbol.dispose`.
pub struct WebCounter {
    value: i32,
}

#[rex::object]
impl WebCounter {
    #[rex(get)]
    pub fn value(&self) -> i32 {
        self.value
    }

    pub fn bump(&self) -> i32 {
        self.value.saturating_add(1)
    }
}

/// Pure-Rust logic called from TypeScript through wasm (`REX_WEB`).
#[rex::module]
impl WebRust {
    pub fn combine(a: i32, b: i32) -> i32 {
        a.saturating_add(b)
    }

    pub fn greet(name: &str) -> String {
        format!("hello, {name}")
    }

    pub fn translate(point: Point, dx: i32, dy: i32) -> Point {
        Point {
            x: point.x.saturating_add(dx),
            y: point.y.saturating_add(dy),
        }
    }

    pub fn axis_name(axis: Axis) -> String {
        match axis {
            Axis::Horizontal => "horizontal".into(),
            Axis::Vertical => "vertical".into(),
        }
    }

    pub fn apply_step(value: i32, step: Step) -> i32 {
        match step {
            Step::Idle => value,
            Step::By { delta } => value.saturating_add(delta),
        }
    }

    pub fn make_counter(start: i32) -> Arc<WebCounter> {
        Arc::new(WebCounter { value: start })
    }

    pub fn emit_fixture_tick(count: i32) {
        rex::web::emit("WebFixture", "tick", count);
    }

}

#[rex::module(web = "WebFixturePlatform")]
pub trait WebFixture {
    fn add(&self, a: i32, b: i32) -> i32;
    fn echo(&self, text: &str) -> String;
    fn reversed(&self, data: &[u8]) -> Vec<u8>;
    fn maybe(&self, value: Option<i32>) -> Option<i32>;
    fn sorted(&self, values: &[i32]) -> Vec<i32>;
    fn flip(&self, value: bool) -> bool;
    #[rex(get)]
    fn label(&self) -> String;
    #[rex(get, set)]
    fn caption(&self) -> String;
    async fn delayed(&self, ms: i32) -> i32;
    async fn echo_delayed(&self, text: &str) -> String;
    fn run_callback(&self, f: &rex::Closure<(i32,), i32>) -> i32;
    fn touch_buffer(&self, buffer: &rex::RexBuffer) -> i32;
    #[rex(event)]
    fn tick(count: i32);
}