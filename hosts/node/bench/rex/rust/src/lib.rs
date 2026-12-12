//! The Node benchmark module, declared in Rust; `rex-codegen generate` writes its Swift Spec into `bench/rex/Sources/BenchRex`.

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct BenchState {
    pub bundle_id: Option<String>,
    pub frontmost_bundle_id: Option<String>,
    pub role: Option<String>,
    pub placeholder: Option<String>,
    pub description: Option<String>,
    pub focused: bool,
    pub value: Option<String>,
    pub window_open: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Tick {
    pub index: i64,
    pub label: String,
}

#[rex::module(swift = "Bench")]
pub trait Bench {
    fn add(&self, a: i64, b: i64) -> i64;
    fn echo(&self, text: &str) -> String;
    async fn async_noop(&self) -> bool;
    async fn async_echo(&self, text: &str) -> String;
    #[rex(main_actor)]
    async fn on_main(&self) -> bool;
    #[rex(name = "stateJSON")]
    fn state_json(&self) -> String;
    fn state_record(&self) -> BenchState;
    fn emit_ticks(&self, count: i64);
    #[rex(event)]
    fn tick(payload: Tick);
}

