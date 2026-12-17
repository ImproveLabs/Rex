//! The modules the end-to-end tests call, declared in Rust (REX.md, section 5). `rex-codegen generate` writes their
//! Swift Specs and types into `rex-apple/Sources/RexAppleFixture/rex-apple-fixture` (`[package.metadata.rex]`), and the Swift
//! classes in `rex-apple/Sources/RexAppleFixture` implement them.

/// How `Clipboard::format` sees a text.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, rex::Enum)]
pub enum ClipFormat {
    Plain,
    Rich,
}
#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct ClipboardChange {
    pub text: String,
    pub count: i64,
}

#[derive(Debug, Clone, Default, PartialEq, rex::Record)]
pub struct ClipItem {
    pub text: String,
    pub tags: Vec<String>,
    pub pinned: bool,
    pub score: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Item {
    pub id: i64,
    pub name: String,
    pub quantity: u32,
    pub condition: Condition,
    pub tags: Vec<String>,
    pub location: Option<Location>,
    pub photo: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Location {
    pub aisle: String,
    pub shelf: i32,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Stock {
    pub items: Vec<Item>,
    pub by_aisle: std::collections::HashMap<String, Vec<i64>>,
    pub last_change: Option<Change>,
    pub weight_kg: f64,
    pub reviews: Vec<Review>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, rex::Enum)]
pub enum Condition {
    New,
    Used,
    NeedsRepair,
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Change {
    Added(Item),
    Removed(i64),
    Moved { id: i64, to: Location },
    Reviewed(Review),
    Rated { id: i64, review: Review },
    Cleared,
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Review {
    Approved,
    Rejected { reason: String, again: bool },
    Pending(i32),
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Shape {
    Empty,
    Circle(f64),
    Dot(Point),
    Segment { from: Point, to: Point },
    Polygon(Vec<Point>),
    Nested(Length),
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Length {
    Points(f64),
    Named(String),
}

#[rex::module(swift = "RexBuffers")]
pub trait RexBuffers {
    fn frame(&self) -> rex::RexBuffer;
    fn exchange(&self, tick: i32);
    fn reset_checks(&self);
    fn checked(&self) -> i64;
    fn errors(&self) -> i64;
    fn first_error(&self) -> String;
    fn swift_driven(&self, frames: i64, start: i64, step: u64, context: u64, snapshot: bool) -> i64;
    fn no_call(&self, buffer: &rex::RexBuffer, frames: i64, start: i64) -> i64;
    fn touch(&self, buffer: &rex::RexBuffer, offset: i64, value: u8) -> rex::RexBuffer;
    fn sum(&self, buffer: &rex::RexBuffer, stride: i64) -> i64;
    fn last_address(&self) -> i64;
    fn echo(&self, buffer: &rex::RexBuffer) -> rex::RexBuffer;
    fn echo_bytes(&self, data: &[u8]) -> Vec<u8>;
    fn take(&self, buffer: &rex::RexBuffer);
    fn nop(&self, value: i32);
    async fn sum_later(&self, buffer: &rex::RexBuffer) -> i64;
    fn exchange_bytes(&self, commands: &[u8], tick: i32) -> Vec<u8>;
    fn close_frame(&self);
    fn fresh_frame(&self) -> rex::RexBuffer;
    async fn frame_later(&self) -> rex::RexBuffer;
    async fn closed_later(&self) -> rex::RexBuffer;
    fn forget_frame(&self);
    fn frame_released(&self) -> bool;
    fn live_blocks(&self) -> i64;
    fn view_status(&self, buffer: &rex::RexBuffer) -> String;
    fn stale_view(&self, buffer: &rex::RexBuffer) -> String;
    fn wrist_view(&self, buffer: &rex::RexBuffer) -> String;
    fn phase_checks(&self, step: u64, context: u64) -> String;
    fn bench_swift(&self, n: i64) -> String;
}

#[rex::module(swift = "BuildInfo")]
pub trait BuildInfo {
    #[rex(get)]
    fn swift_language_mode(&self) -> i32;
}

#[rex::module(swift = "Callbacks")]
pub trait Callbacks {
    fn map(&self, items: &[String], transform: &rex::Closure<(String,), String>) -> Vec<String>;
    fn adjust(&self, item: &ClipItem, change: &rex::Closure<(ClipItem, i64), ClipItem>) -> ClipItem;
    fn count(&self, limit: i64, report: &rex::Closure<(i64,), ()>);
    fn store(&self, transform: &rex::Closure<(String,), String>);
    fn call_stored(&self, text: &str) -> String;
    fn release_stored(&self);
    fn iterate(&self, times: i64, start: i64, step: &rex::Closure<(i64,), i64>) -> i64;
    async fn map_async(&self, text: &str, transform: &rex::AsyncClosure<(String,), String>) -> String;
    fn spread(&self, join: &rex::Closure<(i32, i64, f64, bool, String, f32, Vec<i32>, Vec<u8>), String>) -> String;
    fn mix(&self, times: i64, f: &rex::Closure<(i32, i64, f32, f64, bool), f64>) -> f64;
    fn twice(&self, value: i64) -> i64;
    #[rex(installed)]
    fn profiles(create: rex::Closure<(ClipItem,), bool>, release: rex::Closure<(i64,), ()>);
    #[rex(installed)]
    fn stepper(step: rex::Closure<(i64,), i64>);
    #[rex(installed)]
    fn async_hook(run: rex::AsyncClosure<(String,), String>);
    fn has_profiles(&self) -> bool;
    fn create_profile(&self, item: &ClipItem) -> bool;
    fn release_profile(&self, id: i64);
    fn has_stepper(&self) -> bool;
    fn step_installed(&self, value: i64) -> i64;
    fn iterate_installed(&self, times: i64, start: i64) -> i64;
    fn iterate_installed_lookup(&self, times: i64, start: i64) -> i64;
    async fn run_async_hook(&self, text: &str) -> String;
}

#[derive(rex::ErrorCodes)]
pub enum ClipboardError {
    #[rex(code = "ERR_CLIPBOARD_EMPTY")]
    Empty { message: String, attempts: u32 },
    /// Nothing to pick
    #[rex(code = "ERR_NOTHING_TO_PICK")]
    NothingToPick { delay_ms: i64 },
}

#[rex::module(swift = "Clipboard")]
pub trait Clipboard {
    fn add(&self, a: i64, b: i64) -> i64;
    fn scale(&self, value: f64, factor: f32) -> f64;
    fn read(&self) -> Option<String>;
    fn write(&self, text: &str);
    fn echo(&self, text: &str) -> String;
    fn round_trip(&self, item: &ClipItem) -> ClipItem;
    fn noop(&self);
    fn store(&self, item: &ClipItem) -> i64;
    fn items(&self, tag: Option<&str>) -> Vec<ClipItem>;
    fn format(&self, text: &str) -> ClipFormat;
    #[rex(throws(ClipboardError))]
    fn must_read(&self) -> String;
    #[rex(throws(ClipboardError))]
    async fn pick(&self, delay_ms: i64) -> String;
    async fn clear(&self);
    fn simulate_java_script_listener(&self, event: &str, listening: bool);
    fn clear_and_notify(&self);
    #[rex(get)]
    fn ready(&self) -> bool;
    #[rex(get)]
    fn change_count(&self) -> i64;
    #[rex(get)]
    fn cancellations(&self) -> i64;
    #[rex(get)]
    fn hooks(&self) -> Vec<String>;
    /// Sent by `write`, with the new text and the number of writes so far.
    #[rex(event, observed)]
    fn changed(payload: ClipboardChange);
    /// Sent by `clear_and_notify`.
    #[rex(event, observed)]
    fn cleared();
}

#[rex::module(swift = "Handles")]
pub trait Handles {
    #[rex(swift = "Token")]
    fn make_token(&self, name: &str) -> rex::SharedRef;
    #[rex(swift = "Token")]
    fn maybe_token(&self, name: Option<&str>) -> Option<rex::SharedRef>;
    #[rex(swift = "Stranger")]
    fn make_stranger(&self, name: &str) -> rex::SharedRef;
    fn token_name(&self, #[rex(swift = "Token")] token: Option<&rex::SharedRef>) -> String;
    fn is_alive(&self, name: &str) -> bool;
    fn hold(&self, #[rex(swift = "Token")] token: Option<&rex::SharedRef>);
    #[rex(swift = "Token")]
    fn held_token(&self) -> Option<rex::SharedRef>;
    fn is_held(&self, #[rex(swift = "Token")] token: &rex::SharedRef) -> bool;
    fn with_token(&self, name: &str, #[rex(swift = "Token")] r#use: &rex::Closure<(rex::SharedRef,), String>)
        -> String;
    fn from_closure(&self, #[rex(swift = "Token")] make: &rex::Closure<(), Option<rex::SharedRef>>) -> String;
    fn announce_token(&self, name: &str);
    async fn name_later(&self, #[rex(swift = "Token")] token: &rex::SharedRef) -> String;
    #[rex(swift = "Token")]
    async fn token_later(&self, name: &str) -> rex::SharedRef;
    #[rex(swift = "Token")]
    async fn maybe_token_later(&self, name: Option<&str>) -> Option<rex::SharedRef>;
    #[rex(swift = "Token", main_actor)]
    fn token_on_main(&self, name: &str) -> rex::SharedRef;
    #[rex(main_actor)]
    fn name_on_main(&self, #[rex(swift = "Token")] token: &rex::SharedRef) -> String;
    #[rex(get)]
    fn described_count(&self) -> i64;
    #[rex(get, swift = "Token")]
    fn current(&self) -> Option<rex::SharedRef>;
    #[rex(event)]
    fn token(#[rex(swift = "Token")] payload: rex::SharedRef);
}

#[rex::module(swift = "Inventory", rs)]
pub trait Inventory {
    fn apply(&self, change: &Change) -> Stock;
    fn condition(&self, id: i64) -> Option<Condition>;
    fn echo(&self, stock: &Stock) -> Stock;
    #[rex(event)]
    fn changed(payload: Change);
}

#[rex::module(swift = "MainThread")]
pub trait MainThread {
    #[rex(main_actor)]
    async fn is_main_thread(&self) -> bool;
    #[rex(main_actor)]
    async fn set_title(&self, title: &str) -> String;
    #[rex(main_actor)]
    async fn current_title(&self) -> String;
    #[rex(main_actor)]
    async fn title_length(&self) -> i64;
    #[rex(main_actor)]
    fn peek_title(&self) -> String;
    fn occupy_cooperative_pool(&self) -> i64;
    fn release_cooperative_pool(&self, blocked: i64);
}

#[rex::module(swift = "Shapes", rs)]
pub trait Shapes {
    fn describe(&self, shape: &Shape) -> String;
    fn round_trip(&self, shape: &Shape) -> Shape;
    fn all(&self, shapes: &[Shape]) -> Vec<Shape>;
    fn first(&self, shapes: &[Shape]) -> Option<Shape>;
    fn transform(&self, shape: &Shape, change: &rex::Closure<(Shape,), Shape>) -> Shape;
    async fn later(&self, shape: &Shape) -> Shape;
    fn announce(&self, shape: &Shape);
    #[rex(event)]
    fn drawn(payload: Shape);
}
