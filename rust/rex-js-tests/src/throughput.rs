use crate::bench::{Inner, Row};
use std::sync::atomic::{AtomicU32, Ordering};

pub struct Counter(AtomicU32);
#[rex::object]
impl Counter {
    #[inline(never)]
    pub fn increment(&self) -> u32 {
        self.0.fetch_add(1, Ordering::Relaxed) + 1
    }
}
#[rex::listener]
pub trait Rows: Send + Sync {
    fn accept(&self, value: Row);
}
pub struct Throughput;
#[rex::module]
impl Throughput {
    pub fn counter() -> Counter {
        Counter(AtomicU32::new(0))
    }
    pub async fn ready(value: f64) -> f64 {
        crate::bench::Bench::add(value, 1.0)
    }
    pub fn start_listener(listener: Box<dyn Rows>, count: u32) {
        std::thread::spawn(move || {
            for index in 0..count {
                listener.accept(Row {
                    x: index as f64,
                    active: true,
                    name: "river".into(),
                    rank: 7,
                    amount: 2.,
                    detail: Inner { score: 3., note: "brook".into() },
                });
            }
        });
    }
}
