//! The default worker stays responsive through a burst, then sleeps inside the executor.
use async_executor::Executor;
use std::{future::Future, pin::Pin, sync::OnceLock};

pub type Task = Pin<Box<dyn Future<Output = ()> + Send + 'static>>;
type Spawn = Box<dyn Fn(Task) + Send + Sync>;
static SPAWN: OnceLock<Spawn> = OnceLock::new();

/// Install once at startup, before the first lookup. Schedule each task for polling off the JS thread.
pub fn set_executor(spawn: impl Fn(Task) + Send + Sync + 'static) -> crate::Result<()> {
    SPAWN
        .set(Box::new(spawn))
        .map_err(|_| crate::Error::new("ERR_REXC_EXECUTOR", "the JavaScript executor was already configured"))
}

pub(super) fn spawn(task: Task) {
    SPAWN.get_or_init(|| {
        static EXECUTOR: Executor<'static> = Executor::new();
        std::thread::Builder::new()
            .name("rexc-js".into())
            .spawn(|| loop {
                futures_lite::future::block_on(EXECUTOR.tick());
                let mut idle = 0;
                while idle < 512 {
                    if EXECUTOR.try_tick() {
                        idle = 0
                    } else {
                        idle += 1;
                        std::hint::spin_loop();
                    }
                }
            })
            .expect("start Rexc worker");
        Box::new(|task| EXECUTOR.spawn(task).detach())
    })(task)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn installs_one_external_spawner() {
        let (send, recv) = std::sync::mpsc::channel();
        let caller = std::thread::current().id();
        set_executor(|task| {
            std::thread::spawn(move || futures_lite::future::block_on(task));
        })
        .unwrap();
        assert!(set_executor(drop).is_err());
        spawn(Box::pin(async move {
            send.send(std::thread::current().id()).unwrap();
        }));
        assert_ne!(caller, recv.recv_timeout(std::time::Duration::from_secs(10)).unwrap());
    }
}
