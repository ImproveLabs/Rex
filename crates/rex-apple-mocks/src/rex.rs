// Converted by rex-convert from the class-first manifests: edit it freely.

#[derive(Debug, Clone, PartialEq, rex::Record)]
pub struct Point {
    pub x: f64,
    pub y: f64,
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
    fn from_closure(&self, make: &rex::Closure<(), Option<rex::SharedRef>>) -> String;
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
    #[rex(installed)]
    fn handlers(scale: rex::Closure<(Shape, f64), Shape>, tag: rex::Closure<(i64,), String>);
}

/// How far something reaches: a union with a tag, a case of one named value (which crosses as that value, REX.md
/// 5.4) and a case of two (a record named after the case). Only a type here: a Swift Spec names its implementing class,
/// and the fixture has none for it.
#[derive(Debug, Clone, PartialEq, rex::Union)]
pub enum Reach {
    Nowhere,
    Start { online: bool },
    Span { from: i32, to: i32 },
}
