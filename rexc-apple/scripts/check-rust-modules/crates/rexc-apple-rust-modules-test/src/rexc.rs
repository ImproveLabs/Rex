use crate::host_probe::{Colliding, HostProbe, TickListener};

#[rexc::module]
impl HostProbe {
    pub async fn delayed_double(value: i32) -> i32 {
        crate::host_probe::delayed_double(value).await
    }

    pub fn emit_sync(value: i32, listener: Box<dyn TickListener>) {
        crate::host_probe::emit_sync(value, listener);
    }
}

#[rexc::module]
impl Colliding {
    pub fn ping() -> i32 {
        crate::host_probe::ping()
    }
}
