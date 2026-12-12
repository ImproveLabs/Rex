use crate::round_trips::{Failure, Progress};
use std::sync::{
    atomic::{AtomicBool, AtomicU32, Ordering::SeqCst},
    Arc, Mutex, Weak,
};

static JS_THREAD: std::sync::OnceLock<std::thread::ThreadId> = std::sync::OnceLock::new();

pub fn mark_thread() {
    JS_THREAD.get_or_init(|| std::thread::current().id());
}

static LIVE: AtomicU32 = AtomicU32::new(0);
static FUTURES: AtomicU32 = AtomicU32::new(0);
static RUNNING: AtomicU32 = AtomicU32::new(0);
static SHARED: Mutex<Weak<Item>> = Mutex::new(Weak::new());

#[rex::listener]
pub trait Events: Send + Sync {
    fn started(&self, label: &str, item: &Progress, bytes: Option<&[u8]>);
    fn stopped(&self, n: u32);
}
#[rex::listener]
pub trait Observe: Send + Sync {
    fn changed(&self, value: u32);
}

pub struct Item(u32);
impl Item {
    fn new(value: u32) -> Self {
        LIVE.fetch_add(1, SeqCst);
        Self(value)
    }
}
impl Drop for Item {
    fn drop(&mut self) {
        LIVE.fetch_sub(1, SeqCst);
        if self.0 == 9999 {
            panic!("drop panic")
        }
    }
}
#[rex::object]
impl Item {
    #[rex(get)]
    pub fn value(&self) -> u32 {
        self.0
    }
    pub fn add(&self, n: u32) -> u32 {
        self.0 + n
    }
    pub async fn later(&self, label: &str) -> String {
        format!("{label}{}", self.0)
    }
    pub async fn wait(&self, started: Box<dyn Observe>) {
        let _guard = Pending;
        FUTURES.fetch_add(1, SeqCst);
        started.changed(self.0);
        std::future::pending().await
    }
}

struct Pending;
impl Drop for Pending {
    fn drop(&mut self) {
        FUTURES.fetch_sub(1, SeqCst);
    }
}

pub struct Subscription(Arc<AtomicBool>);
impl Drop for Subscription {
    fn drop(&mut self) {
        self.0.store(false, SeqCst);
    }
}
#[rex::object]
impl Subscription {
    pub fn cancel(&self) {
        self.0.store(false, SeqCst);
    }
}

#[derive(rex::Record)]
pub struct Bundle {
    pub entries: Vec<Option<Arc<Item>>>,
}
#[derive(rex::Record)]
pub struct Group {
    pub bundles: Vec<Bundle>,
}
#[derive(rex::Union)]
pub enum Choice {
    Nothing,
    Found { item: Arc<Item> },
}

pub struct Life;
#[rex::module]
impl Life {
    pub fn item(value: u32) -> Item {
        Item::new(value)
    }
    pub fn shared() -> Arc<Item> {
        let mut weak = SHARED.lock().unwrap();
        if let Some(item) = weak.upgrade() {
            return item;
        }
        let item = Arc::new(Item::new(42));
        *weak = Arc::downgrade(&item);
        item
    }
    pub fn read(value: &Item) -> u32 {
        value.0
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
        first.changed(1);
        second.started("start", &Progress { done: 1, total: 2 }, Some(&[5, 6]));
        first.changed(2);
        second.stopped(3);
    }
    pub fn send(listener: Box<dyn Observe>, n: u32) {
        listener.changed(n);
    }
    pub async fn answer(value: &Item, listener: Box<dyn Observe>) -> Result<u32, Failure> {
        listener.changed(value.0);
        if value.0 == 0 {
            Err(Failure::Denied)
        } else {
            Ok(value.0 + 1)
        }
    }
    pub async fn fail() {
        panic!("async panic")
    }
    pub fn subscribe(listener: Arc<dyn Observe>, generation: u32) -> Subscription {
        let active = Arc::new(AtomicBool::new(true));
        for i in 0..2 {
            let active = active.clone();
            let listener = listener.clone();
            RUNNING.fetch_add(1, SeqCst);
            std::thread::spawn(move || {
                while active.load(SeqCst) {
                    listener.changed(generation * 2 + i);
                    std::thread::sleep(std::time::Duration::from_micros(50));
                }
                listener.changed(generation * 2 + i);
                drop(listener);
                RUNNING.fetch_sub(1, SeqCst);
            });
        }
        Subscription(active)
    }
    pub async fn off_thread() -> bool {
        JS_THREAD.get().unwrap() != &std::thread::current().id()
    }
    pub fn live() -> u32 {
        LIVE.load(SeqCst)
    }
    pub fn pending() -> u32 {
        FUTURES.load(SeqCst)
    }
}

#[no_mangle]
pub extern "C" fn check_lifetimes() -> bool {
    for _ in 0..5000 {
        if Life::live() == 0 && Life::pending() == 0 && RUNNING.load(SeqCst) == 0 {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
    }
    eprintln!("objects {} futures {} producers {}", Life::live(), Life::pending(), RUNNING.load(SeqCst));
    false
}
