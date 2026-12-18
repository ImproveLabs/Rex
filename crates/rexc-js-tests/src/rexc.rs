use std::collections::HashMap;
use std::sync::Arc;

use crate::bench::{Bench, Options, Row, State};
use crate::lifetimes::{Bundle, Choice, Events, Group, Item, Life, Observe, Subscription};
use crate::round_trips::{Entry, Failure, Mode, Numbers, Progress, RoundTrips, Status};
use crate::throughput::{Counter, Rows, Throughput};

#[rexc::module]
impl Bench {
    #[inline(never)]
    pub fn noop() {
        crate::bench::noop();
    }
    #[inline(never)]
    pub fn add(a: f64, b: f64) -> f64 {
        crate::bench::add(a, b)
    }
    #[inline(never)]
    pub fn greet(text: String) -> String {
        crate::bench::greet(text)
    }
    #[inline(never)]
    pub fn echo(row: Row) -> Row {
        crate::bench::echo(row)
    }
    #[inline(never)]
    pub fn rows(values: Vec<Row>) -> Vec<Row> {
        crate::bench::rows(values)
    }
    #[inline(never)]
    pub fn state(value: State) -> State {
        crate::bench::state(value)
    }
    #[inline(never)]
    pub fn options(value: Options) -> Options {
        crate::bench::options(value)
    }
    #[inline(never)]
    pub fn sum(values: Vec<f64>) -> f64 {
        crate::bench::sum(values)
    }
    #[inline(never)]
    pub fn increment() -> u32 {
        crate::bench::increment()
    }
}

#[rexc::module(name = "Check")]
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
    pub fn url(input: rexc::Url) -> rexc::Url {
        input
    }
    pub fn date(input: rexc::Date) -> rexc::Date {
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
        crate::round_trips::checked(value)
    }
    pub async fn check_later() -> Result<(), Failure> {
        Err(Failure::Failed { message: "Try again".into(), retry_after_ms: 50 })
    }
    pub fn crash() {
        panic!("fixture panic")
    }
}

#[rexc::module]
impl Life {
    pub fn item(value: u32) -> Item {
        crate::lifetimes::item(value)
    }
    pub fn shared() -> Arc<Item> {
        crate::lifetimes::shared()
    }
    pub fn read(value: &Item) -> u32 {
        crate::lifetimes::read(value)
    }
    pub fn echo(value: Arc<Item>) -> Arc<Item> {
        value
    }
    pub fn group(value: Group) -> Group {
        value
    }
    pub fn bundle(value: Bundle) -> Bundle {
        value
    }
    pub fn choice(value: Choice) -> Choice {
        value
    }
    pub fn emit(first: Box<dyn Observe>, second: Arc<dyn Events>) {
        crate::lifetimes::emit(first, second);
    }
    pub fn send(listener: Box<dyn Observe>, n: u32) {
        listener.changed(n);
    }
    pub async fn answer(value: &Item, listener: Box<dyn Observe>) -> Result<u32, Failure> {
        crate::lifetimes::answer(value, listener).await
    }
    pub async fn fail() {
        panic!("async panic")
    }
    pub fn subscribe(listener: Arc<dyn Observe>, generation: u32) -> Subscription {
        crate::lifetimes::subscribe(listener, generation)
    }
    pub async fn off_thread() -> bool {
        crate::lifetimes::off_thread().await
    }
    pub fn live() -> u32 {
        crate::lifetimes::live()
    }
    pub fn pending() -> u32 {
        crate::lifetimes::pending()
    }
}

#[rexc::module]
impl Throughput {
    pub fn counter() -> Counter {
        crate::throughput::counter()
    }
    pub async fn ready(value: f64) -> f64 {
        Bench::add(value, 1.0)
    }
    pub fn start_listener(listener: Box<dyn Rows>, count: u32) {
        crate::throughput::start_listener(listener, count);
    }
}
