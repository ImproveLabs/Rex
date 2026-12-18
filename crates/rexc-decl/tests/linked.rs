//! What the link crate calls (SERVICES.md 3 and 4): `#[rex::service]` traits, `#[rex::provide]` impls and
//! `#[rex::start]` functions, read as rex-codegen reads them, with the error each wrong shape gives.

use rex_decl::codes;
use rex_decl::linked::{Platforms, ServicePath};
use rex_decl::read_file;

#[test]
fn reads_services_providers_and_start_hooks() {
    let source = r#"
        use vrcode_startup::OpeningScene;
        use std::sync::Arc;

        /// What the opening asks of the scene.
        #[rex::service]
        pub trait Scene: Send + Sync {
            fn ready(&self) -> bool;
            fn viewer<'a>(&'a self, from: &'a str) -> Option<&'a str> { None }
        }

        #[rex::service(optional, android)]
        pub trait Telemetry: Send + Sync + std::fmt::Debug { fn count(&self) -> usize; }

        #[rex::provide]
        impl OpeningScene for FrameScene { fn ready(&self) -> bool { true } }

        #[rex::provide(apple, web)]
        impl crate::Scene for LocalScene { fn ready(&self) -> bool { true } }

        #[rex::provide]
        impl other_crate::scenes::Remote for RemoteScene {}

        #[rex::start]
        pub fn start() {}

        mod boot {
            #[rex::start(host, android)]
            pub fn subscribe() -> () {}
        }

        #[start]
        pub fn not_rex() {}
    "#;
    let declarations = read_file(source).unwrap();
    let services: Vec<_> = declarations.services.iter().map(|s| (s.name.as_str(), s.optional, s.platforms)).collect();
    let android = Platforms { android: true, apple: false, web: false };
    assert_eq!(services, [("Scene", false, Platforms::ALL), ("Telemetry", true, android)]);
    assert_eq!(declarations.services[0].doc.as_deref(), Some("What the opening asks of the scene."));
    let providers: Vec<_> = declarations.providers.iter().map(|p| (p.ty.as_str(), p.service.clone())).collect();
    let path = |krate: Option<&str>, name: &str| ServicePath { krate: krate.map(str::to_string), name: name.into() };
    assert_eq!(
        providers,
        [
            ("FrameScene", path(Some("vrcode_startup"), "OpeningScene")),
            ("LocalScene", path(None, "Scene")),
            ("RemoteScene", path(Some("other_crate"), "Remote")),
        ]
    );
    assert_eq!(declarations.providers[1].platforms.names(), ["apple", "web"]);
    let starts: Vec<_> = declarations.starts.iter().map(|s| (s.name.as_str(), s.host, s.platforms)).collect();
    assert_eq!(starts, [("start", false, Platforms::ALL), ("subscribe", true, android)]);
}

#[test]
fn each_wrong_shape_names_the_declaration_and_the_fix() {
    for (source, code, detail) in [
        ("#[rex::service] trait Scene: Send + Sync {}", codes::SERVICE_SHAPE, "public"),
        ("#[rex::service] pub trait Scene {}", codes::SERVICE_SHAPE, "Send + Sync"),
        ("#[rex::service] pub trait Scene: Send {}", codes::SERVICE_SHAPE, "Send + Sync"),
        ("#[rex::service] pub trait Scene<T>: Send + Sync {}", codes::SERVICE_SHAPE, "not generic"),
        ("#[rex::service] pub trait Scene: Send + Sync { type Item; }", codes::SERVICE_SHAPE, "only methods"),
        ("#[rex::service] pub trait Scene: Send + Sync { fn new() -> u8; }", codes::SERVICE_SHAPE, "`&self`"),
        ("#[rex::service] pub trait Scene: Send + Sync { fn set(&mut self); }", codes::SERVICE_SHAPE, "`&self`"),
        (
            "#[rex::service] pub trait Scene: Send + Sync { fn get<T>(&self) -> T; }",
            codes::SERVICE_SHAPE,
            "not generic",
        ),
        ("#[rex::service] pub trait Scene: Send + Sync { async fn load(&self); }", codes::SERVICE_SHAPE, "not `async`"),
        ("#[rex::service] pub trait Scene: Send + Sync { fn copy(&self) -> Self; }", codes::SERVICE_SHAPE, "`Self`"),
        (
            "#[rex::service] pub trait Scene: Send + Sync { fn eq(&self, o: &Self) -> bool; }",
            codes::SERVICE_SHAPE,
            "`Self`",
        ),
        (
            "#[rex::service] pub trait Scene: Send + Sync { fn it(&self) -> impl Copy; }",
            codes::SERVICE_SHAPE,
            "impl Trait",
        ),
        ("#[rex::service(kotlin = \"a.B\")] pub trait Scene: Send + Sync {}", codes::ATTRIBUTE, "unknown argument"),
        ("#[rex::service(android, android)] pub trait Scene: Send + Sync {}", codes::ATTRIBUTE, "named once"),
        ("#[cfg(test)]\n#[rex::service] pub trait Scene: Send + Sync {}", codes::CONDITIONAL, "conditional"),
        ("#[cfg_attr(unix, rex::service)] pub trait Scene: Send + Sync {}", codes::CONDITIONAL, "conditional"),
        ("#[rex::provide] impl FrameScene {}", codes::PROVIDER_SHAPE, "implements a service"),
        ("#[rex::provide] impl<T> Scene for Frame<T> {}", codes::PROVIDER_SHAPE, "not generic"),
        ("#[rex::provide] impl Scene for frames::Frame {}", codes::PROVIDER_SHAPE, "named alone"),
        ("#[rex::provide] impl Scene<u8> for Frame {}", codes::PROVIDER_SHAPE, "no generic arguments"),
        ("#[rex::provide(optional)] impl Scene for Frame {}", codes::ATTRIBUTE, "unknown argument"),
        ("#[rex::start] fn start() {}", codes::START_SHAPE, "public"),
        ("#[rex::start] pub fn start(x: u8) {}", codes::START_SHAPE, "no parameters"),
        ("#[rex::start] pub fn start() -> bool { true }", codes::START_SHAPE, "returns nothing"),
        ("#[rex::start] pub async fn start() {}", codes::START_SHAPE, "plain function"),
        ("#[rex::start] pub fn start<T>() {}", codes::START_SHAPE, "not generic"),
        ("#[rex::start(main)] pub fn start() {}", codes::ATTRIBUTE, "unknown argument"),
        ("#[cfg(unix)]\nmod boot { #[rex::start] pub fn start() {} }", codes::CONDITIONAL, "#[rex::start(android)]"),
    ] {
        let error = match read_file(source) {
            Err(error) => error,
            Ok(_) => panic!("{source}: read without an error"),
        };
        assert_eq!(error.code, code, "{source}: {}", error.text());
        assert!(error.text().contains(detail), "{source}: {}", error.text());
    }
}
