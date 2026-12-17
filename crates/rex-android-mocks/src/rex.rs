// Converted by rex-convert from the class-first manifests: edit it freely.

pub use rex_shared_types::types::{Anchor, Placement};

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Blob {
    pub name: String,
    pub data: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct KeyEvent {
    pub code: i32,
    pub name: String,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Prompt {
    pub question: String,
    pub consent: Consent,
    pub previous: Option<Consent>,
    pub history: Vec<Consent>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Sizes {
    pub small: u8,
    pub medium: u16,
    pub large: u32,
    pub maybe: Option<u16>,
    pub many: Vec<u32>,
    pub named: std::collections::HashMap<String, u8>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Tick {
    pub count: i32,
    pub label: String,
    pub at: Option<Point>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct WindowId {
    pub value: i32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, rex::Enum)]
pub enum Mode {
    Fast,
    Slow,
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Aim {
    At(Target),
    Toward { target: Target, previous: Option<Target>, path: Vec<Target> },
    Away,
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Change {
    Opened { id: i32, title: String },
    Launched { id: i32, title: String },
    Placed(Option<f64>),
    Count(i32),
    Total(i32),
    Suspended(WindowId),
    Forget(WindowId),
    Paused(String),
    Resumed(String),
    Answered(Consent),
    Asked(Prompt),
    Moved(Placement),
    Docked { to: Anchor, from: Option<Anchor> },
    Closed,
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Consent {
    Granted,
    Denied { reason: String, retry: bool },
    Later(i32),
}

#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Target {
    Index(i32),
    At { x: f64, y: f64 },
    None,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct ActivityChange {
    pub activity: rex::ActivityId,
    pub state: String,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Offset {
    pub dx: f64,
    pub dy: f64,
}

#[derive(rex::ErrorCodes)]
pub enum ClipboardError {
    /// No clipboard entry named {name}
    #[rex(code = "ERR_CLIPBOARD_ENTRY")]
    Missing { name: String, retry_after_ms: u32 },
    #[rex(code = "ERR_CLIPBOARD_BUSY")]
    Busy { message: String, history: Vec<String> },
}

#[rex::module(kotlin = "rex.extra.ClipboardModule")]
pub trait Clipboard {
    fn write(&self, value: &str);
    fn read(&self) -> String;
    #[rex(throws(ClipboardError), rs)]
    fn entry(&self, name: &str) -> String;
    #[rex(throws(ClipboardError), rs)]
    async fn entry_later(&self) -> String;
}

#[rex::module(kotlin = "rex.extra.PlacementsModule")]
pub trait Placements {
    fn nudge(&self, placement: &Placement, dx: f64) -> Placement;
    fn anchors(&self) -> Vec<Anchor>;
}

#[rex::module(kotlin = "rex.test.AdderModule")]
pub trait Adder {
    fn add(&self, a: i32, b: i32) -> i32;

    #[rex(js)]
    fn bump_from_js(&self);

    #[rex(rs)]
    fn bump_from_rust(&self, by: i32) -> i32;

    #[rex(event, rs)]
    fn rust_tick(by: i32);

    #[rex(event, js)]
    fn js_tick(value: i32);
}

#[rex::module(kotlin = "rex.test.BufferModule")]
pub trait RexBuffers {
    fn frame(&self) -> rex::RexBuffer;
    fn exchange(&self, tick: i32);
    fn allocated_bytes(&self) -> i64;
    fn reset_checks(&self);
    fn checked(&self) -> i32;
    fn errors(&self) -> i32;
    fn first_error(&self) -> String;
    fn touch(&self, buffer: &rex::RexBuffer, offset: i32, value: i32) -> rex::RexBuffer;
    fn sum(&self, buffer: &rex::RexBuffer, stride: i32) -> i64;
    fn last_address(&self) -> i64;
    fn echo(&self, buffer: &rex::RexBuffer) -> rex::RexBuffer;
    fn echo_bytes(&self, data: &[u8]) -> Vec<u8>;
    fn take(&self, buffer: &rex::RexBuffer);
    async fn sum_later(&self, buffer: &rex::RexBuffer) -> i32;
    fn nop(&self, value: i32);
    fn exchange_bytes(&self, commands: &[u8], tick: i32) -> Vec<u8>;
    fn close_frame(&self);
    fn fresh_frame(&self) -> rex::RexBuffer;
    async fn frame_later(&self) -> rex::RexBuffer;
    async fn frame_now(&self) -> rex::RexBuffer;
    async fn closed_later(&self) -> rex::RexBuffer;
    fn forget_frame(&self);
    fn frame_collected(&self) -> bool;
    fn view_status(&self, buffer: &rex::RexBuffer) -> String;
    fn stale_view(&self, buffer: &rex::RexBuffer) -> String;
    fn wrist_view(&self, buffer: &rex::RexBuffer) -> String;
}

#[rex::module(kotlin = "rex.test.ChangesModule")]
pub trait Changes {
    #[rex(rs)]
    fn echo(&self, change: &Change) -> Change;
    #[rex(rs)]
    fn relay(&self, change: &Change, through: &rex::Closure<(Change,), Change>) -> Change;
    #[rex(rs)]
    fn announce(&self, change: &Change);
    #[rex(rs)]
    fn aim(&self, aim: &Aim) -> Aim;
    fn place(&self, placement: &Placement) -> Placement;
    fn reanchor(&self, placement: &Placement, through: &rex::Closure<(Placement,), Anchor>) -> Placement;
    fn sizes(&self, sizes: &Sizes) -> Sizes;
    fn past_sizes(&self) -> Sizes;
    fn seen(&self) -> i32;
    #[rex(get, set, rs)]
    fn last(&self) -> Option<Change>;
    #[rex(event, rs)]
    fn change(payload: Change);
    #[rex(event)]
    fn placed(payload: Placement);
}

#[rex::module(kotlin = "rex.test.RexTestModule")]
pub trait RexTest {
    fn add(&self, a: i32, b: i32) -> i32;
    fn scale(&self, x: f64, by: f64) -> f64;
    fn is_even(&self, n: i64) -> bool;
    fn greet(&self, name: &str) -> String;
    fn maybe_greet(&self, name: Option<&str>) -> Option<String>;
    fn centroid(&self, points: &[Point]) -> Point;
    fn describe(&self, mode: Mode, target: &Target) -> String;
    fn pick(&self, index: i32) -> Target;
    async fn double_later(&self, x: i32, delay_ms: i64) -> i32;
    async fn fail(&self, code: &str) -> i32;
    async fn hang(&self) -> i32;
    async fn triple_later(&self, x: i32, delay_ms: i64) -> i32;
    async fn await_closure(&self, f: &rex::AsyncClosure<(i32,), i32>, x: i32, timeout_ms: i64) -> String;
    async fn relay(&self, f: &rex::AsyncClosure<(i32,), i32>, x: i32) -> i32;
    fn on_async(&self, handler: &rex::AsyncClosure<(i32,), i32>);
    async fn call_async_handler(&self, x: i32) -> String;
    async fn await_text(&self, f: &rex::AsyncClosure<(String,), String>, text: &str) -> i32;
    fn text_length(&self, f: &rex::Closure<(String,), i32>, text: &str) -> i32;
    fn sum_ints(&self, values: &[i32]) -> i64;
    fn sum_longs(&self, values: &[i64]) -> i64;
    fn sum_floats(&self, values: &[f32]) -> f64;
    fn sum_doubles(&self, values: &[f64]) -> f64;
    fn count_true(&self, values: &[bool]) -> i32;
    fn scale_all(&self, label: &str, values: &[f64], factor: i32) -> String;
    #[rex(name = "emitTick")]
    fn send_tick(&self, count: i32);
    fn echo_tick(&self, tick: &Tick) -> Tick;
    fn thread_name(&self) -> String;
    fn clipboard_text(&self) -> Option<String>;
    fn checksum(&self, bytes: &[u8]) -> i64;
    fn reversed_bytes(&self, bytes: &[u8]) -> Vec<u8>;
    fn blob_size(&self, blob: &Blob) -> i32;
    fn make_blob(&self, name: &str, size: i32) -> Blob;
    fn totals(&self, scores: &std::collections::HashMap<String, Vec<i32>>) -> std::collections::HashMap<String, i32>;
    fn point_count(&self, points: &[Point], label: &str) -> String;
    fn many_points(&self, count: i32) -> Vec<Point>;
    fn on_key(&self, handler: &rex::Closure<(KeyEvent,), bool>);
    fn press_key(&self, code: i32) -> bool;
    fn press_key_on_thread(&self, code: i32) -> String;
    fn forget_key_handler(&self);
    fn on_int(&self, handler: &rex::Closure<(i32,), i32>);
    fn on_primitive(&self, handler: &rex::Closure<(i32,), i32>);
    fn on_action(&self, handler: &rex::Closure<(), ()>);
    fn on_ready(&self, handler: &rex::Closure<(), bool>);
    fn press_primitive(&self, code: i32) -> i32;
    fn primitives(
        &self,
        f: &rex::Closure<(i32,), i32>,
        mix: &rex::Closure<(i32, i64, f32, f64, bool), f64>,
        action: &rex::Closure<(), ()>,
        float_of: &rex::Closure<(i64,), f32>,
        test: &rex::Closure<(f64,), bool>,
    ) -> String;
    fn twice(&self, f: &rex::Closure<(i32,), i32>, x: i32) -> i32;
    fn map_points(&self, points: &[Point], transform: &rex::Closure<(Point,), Point>) -> Vec<Point>;
    fn each(&self, labels: &[String], visit: &rex::Closure<(i32, String), ()>) -> i32;
    fn spread(&self, join: &rex::Closure<(i32, i64, f64, bool, String, f32, Vec<i32>, Point), String>) -> String;
    fn map_target(&self, target: &Target, transform: &rex::Closure<(Target,), Target>) -> Target;
    fn map_bytes(&self, bytes: &[u8], transform: &rex::Closure<(Vec<u8>,), Vec<u8>>) -> Vec<u8>;
    fn fail_now(&self, code: &str) -> i32;
    fn fail_plain(&self, message: &str) -> i32;
    #[rex(kotlin = "rex.test.Token")]
    fn make_token(&self, name: &str) -> rex::SharedRef;
    #[rex(kotlin = "rex.test.Token")]
    async fn token_later(&self, name: &str) -> rex::SharedRef;
    #[rex(kotlin = "rex.test.Token")]
    fn maybe_token(&self, name: Option<&str>) -> Option<rex::SharedRef>;
    fn token_name(&self, #[rex(kotlin = "rex.test.Token")] token: Option<&rex::SharedRef>) -> String;
    fn with_token(
        &self,
        name: &str,
        #[rex(kotlin = "rex.test.Token")] r#use: &rex::Closure<(rex::SharedRef,), String>,
    ) -> String;
    fn from_closure(&self, make: &rex::Closure<(), Option<rex::SharedRef>>) -> String;
    #[rex(name = "emitToken")]
    fn send_token(&self, name: &str);
    fn hold(&self, value: Option<&rex::SharedRef>);
    fn held(&self) -> Option<rex::SharedRef>;
    fn describe_object(&self, value: &rex::SharedRef) -> String;
    fn block_for(&self, ms: i32) -> i32;
    #[rex(get, set)]
    fn counter(&self) -> i32;
    #[rex(get)]
    fn title(&self) -> String;
    #[rex(get, set, kotlin = "rex.test.Token")]
    fn current_token(&self) -> Option<rex::SharedRef>;
    #[rex(event, observed)]
    fn tick(payload: Tick);
    #[rex(event)]
    fn token(#[rex(kotlin = "rex.test.Token")] payload: rex::SharedRef);
    #[rex(installed)]
    fn profiles(create: rex::Closure<(KeyEvent,), bool>, release: rex::Closure<(i64,), ()>);
    #[rex(installed)]
    fn installed_int(run: rex::Closure<(i32,), i32>);
    fn has_profiles(&self) -> bool;
    fn create_profile(&self, code: i32, name: &str) -> bool;
    fn release_profile(&self, id: i64);
    fn has_installed_int(&self) -> bool;
    fn call_installed_int(&self, x: i32) -> i32;
}

#[rex::module(kotlin = "dev.improve.rex.extra.ActivityServicesModule")]
pub trait ActivityServices {
    fn activities(&self) -> Vec<rex::ActivityId>;
    fn describe(&self, activity: rex::ActivityId) -> String;
    fn environment(&self) -> String;
    fn front(&self) -> String;
    fn react_package(&self) -> String;
    #[rex(event)]
    fn activity_change(payload: ActivityChange);
}

#[rex::module(kotlin = "dev.improve.rex.extra.UptimeModule")]
pub trait Uptime {
    fn uptime_millis(&self) -> i64;
    fn length(&self, offset: &Offset) -> f64;
}

/// How far something reaches: a union with a tag, a case of one named value (which crosses as that value, REX.md
/// 5.4) and a case of two (a record named after the case).
#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Reach {
    Nowhere,
    Start { online: bool },
    Span { from: i32, to: i32 },
}

/// A module no Kotlin class implements yet: its Spec pins the texts of [`Reach`].
#[rex::module(kotlin = "rex.test.ReachModule")]
pub trait Reaches {
    fn widen(&self, reach: &Reach) -> Reach;
}
