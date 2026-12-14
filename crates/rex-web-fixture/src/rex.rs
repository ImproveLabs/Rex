pub struct WebRust;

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
}