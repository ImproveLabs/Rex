//! Services (SERVICES.md 3): a trait declared with `#[rexc::service]`, provided with `#[rexc::provide]`, installed as
//! the generated link crate installs it, called with `rexc::service`, and faked in a test with `rexc::mock::service`.

use std::sync::atomic::{AtomicUsize, Ordering};

/// What a scene tells the opening.
#[rexc::service]
pub trait Scene: Send + Sync {
    fn ready(&self) -> bool;
    fn name(&self) -> String {
        "scene".into()
    }
}

#[derive(Default)]
pub struct RoomScene;

#[rexc::provide]
impl Scene for RoomScene {
    fn ready(&self) -> bool {
        true
    }
}

pub struct FakeScene {
    ready: bool,
}

impl Scene for FakeScene {
    fn ready(&self) -> bool {
        self.ready
    }
    fn name(&self) -> String {
        "fake".into()
    }
}

/// Never provided in this test binary.
#[rexc::service]
pub trait Clock: Send + Sync {
    fn now(&self) -> u64;
}

/// Optional: only `rexc::try_service` reaches it.
#[rexc::service(optional)]
pub trait Telemetry: Send + Sync {
    fn count(&self) -> usize;
}

#[derive(Default)]
pub struct Counter(AtomicUsize);

#[rexc::provide]
impl Telemetry for Counter {
    fn count(&self) -> usize {
        self.0.fetch_add(1, Ordering::SeqCst) + 1
    }
}

/// Only on Android's backend: absent elsewhere, as a member with `#[rexc(android)]` is.
#[rexc::service(android)]
pub trait AndroidOnly: Send + Sync {
    fn api_level(&self) -> u32;
}

#[test]
fn a_service_is_its_installed_provider_once() {
    let provider: &'static RoomScene = Box::leak(Box::default());
    // Another test may have installed it first: the first install wins and a second is refused.
    let first = rexc::services::install::<dyn Scene>(provider);
    assert!(!rexc::services::install::<dyn Scene>(Box::leak(Box::<RoomScene>::default())));
    let scene = rexc::service::<dyn Scene>();
    assert!(scene.ready());
    assert_eq!(scene.name(), "scene");
    if first {
        assert!(std::ptr::addr_eq(scene, provider));
    }
}

#[test]
fn no_provider_is_err_rexc_no_service_naming_the_trait() {
    let error = rexc::try_service::<dyn Clock>().err().expect("nothing provides Clock");
    assert_eq!(error.code, "ERR_REXC_NO_SERVICE");
    assert!(error.message.contains("services::Clock"), "{}", error.message);
    let panic = std::panic::catch_unwind(|| rexc::service::<dyn Clock>().now()).expect_err("no provider panics");
    let message = panic.downcast_ref::<String>().cloned().unwrap_or_default();
    assert!(message.contains("ERR_REXC_NO_SERVICE") || message.contains("has no provider"), "{message}");
}

#[test]
fn an_optional_service_is_reached_with_try_service() {
    assert!(
        rexc::try_service::<dyn Telemetry>().is_ok()
            || rexc::services::install::<dyn Telemetry>(Box::leak(Box::<Counter>::default()))
    );
    let telemetry = rexc::try_service::<dyn Telemetry>().expect("installed");
    let before = telemetry.count();
    assert_eq!(telemetry.count(), before + 1);
}

#[test]
fn a_fake_wins_while_its_guard_lives() {
    {
        let _scene = rexc::mock::service::<dyn Scene>(FakeScene { ready: false });
        let scene = rexc::service::<dyn Scene>();
        assert!(!scene.ready());
        assert_eq!(scene.name(), "fake");
        {
            // A second fake on the same thread replaces the first, and its guard puts the first back.
            let _inner = rexc::mock::service::<dyn Scene>(FakeScene { ready: true });
            assert!(rexc::service::<dyn Scene>().ready());
        }
        assert!(!rexc::service::<dyn Scene>().ready());
    }
    // Without a fake, the provider (when another test installed one) or nothing.
    if let Ok(scene) = rexc::try_service::<dyn Scene>() {
        assert_eq!(scene.name(), "scene");
    }
}

#[test]
fn a_fake_stands_in_for_a_service_nothing_provides() {
    struct Fixed;
    impl Clock for Fixed {
        fn now(&self) -> u64 {
            42
        }
    }
    let _clock = rexc::mock::service::<dyn Clock>(Fixed);
    assert_eq!(rexc::service::<dyn Clock>().now(), 42);
}

#[test]
fn a_platform_service_exists_only_on_its_backend() {
    // On the Android backend (Android, Linux, Windows, or macOS with `jvm`) the service exists, with no provider.
    // Elsewhere it is not declared, so naming it would not compile.
    rexc::on_android! {
        assert!(rexc::try_service::<dyn AndroidOnly>().is_err());
    }
}

#[test]
fn has_host_is_false_without_a_platform_host() {
    // A desktop test has no RexcHost on the Android backend; the Apple backend's and the web's registry is the
    // process's own. With `mock` there is never a host.
    let own_registry = cfg!(any(target_arch = "wasm32", all(target_vendor = "apple", not(feature = "jvm"))));
    assert_eq!(rexc::has_host(), own_registry && !cfg!(feature = "mock"));
}
