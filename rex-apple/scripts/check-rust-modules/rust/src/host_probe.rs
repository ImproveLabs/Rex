#[rex::listener]
pub trait TickListener: Send + Sync {
    fn on_tick(&self, value: i32);
}

pub struct HostProbe;

#[rex::module]
impl HostProbe {
    pub async fn delayed_double(value: i32) -> i32 {
        std::thread::sleep(std::time::Duration::from_millis(15));
        value * 2
    }

    pub fn emit_sync(value: i32, listener: Box<dyn TickListener>) {
        listener.on_tick(value);
    }
}

pub struct Colliding;

#[rex::module]
impl Colliding {
    pub fn ping() -> i32 {
        1
    }
}
