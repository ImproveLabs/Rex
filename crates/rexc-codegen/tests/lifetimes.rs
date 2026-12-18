use std::path::{Path, PathBuf};
use std::process::Command;

use rex_codegen::project;

fn fixture() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/crates/rex-lifetimes-fixture")
}

fn scratch(test: &str, source: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("rex-lifetimes-{test}-{}", std::process::id()));
    std::fs::create_dir_all(root.join("src")).unwrap();
    std::fs::write(
        root.join("Cargo.toml"),
        "[package]\nname = \"sample\"\nversion = \"0.1.0\"\nedition = \"2021\"\n[workspace]\n",
    )
    .unwrap();
    std::fs::write(root.join("src/lib.rs"), source).unwrap();
    root.join("Cargo.toml")
}

const OBJECT: &str = "#[rex::object] impl Item { pub fn update(&self) {} }";
const LISTENER: &str = "#[rex::listener] trait Signal: Send + Sync { fn changed(&self, id: u32); }";

#[test]
fn stage_two_outputs_match_and_typecheck_with_using_and_abort_signal() {
    project::generate(&fixture().join("Cargo.toml"), true).unwrap();
    let run = Command::new(std::env::var_os("TSC").unwrap_or_else(|| "tsc".into()))
        .current_dir(fixture())
        .args([
            "--strict",
            "--exactOptionalPropertyTypes",
            "--noEmit",
            "--target",
            "ES2022",
            "--module",
            "ESNext",
            "--moduleResolution",
            "bundler",
            "usage.ts",
        ])
        .output()
        .expect("run tsc");
    assert!(run.status.success(), "{}", String::from_utf8_lossy(&run.stdout));

    let old = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/crates/rex-rust-exports-fixture");
    let run = Command::new(std::env::var_os("TSC").unwrap_or_else(|| "tsc".into()))
        .current_dir(&old)
        .args([
            "--strict",
            "--noEmit",
            "--target",
            "ES2022",
            "--lib",
            "ES2022",
            "--module",
            "ESNext",
            "--moduleResolution",
            "bundler",
            "usage.ts",
        ])
        .output()
        .expect("run tsc");
    assert!(run.status.success(), "{}", String::from_utf8_lossy(&run.stdout));
    assert!(!std::fs::read_to_string(old.join("generated/typescript/types.gen.ts")).unwrap().contains("Disposable"));
}

#[test]
fn fingerprint_includes_transitively_reached_objects_and_listeners() {
    let source = format!(
        r#"
        {OBJECT}
        {LISTENER}
        #[derive(rex::Record)]
        struct Wrapper {{ value: Arc<Item> }}
        #[rex::module]
        impl Items {{
            pub fn start(signal: Arc<dyn Signal>) -> Wrapper {{ todo!() }}
        }}
    "#
    );
    let text = |source: &str| {
        let manifest = scratch("fingerprint", source);
        let generated = project::files(&project::read(&manifest).unwrap()).unwrap();
        let json: serde_json::Value = serde_json::from_str(&generated["rex.json"]).unwrap();
        std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
        json["modules"][0]["fingerprint"].clone()
    };
    let original = text(&source);
    assert_ne!(original, text(&source.replace("fn update", "fn renamed")));
    assert_ne!(original, text(&source.replace("fn changed", "fn updated")));
    assert_eq!(original, text(&source.replace("fn update", "/* docs */ fn update")));
}

#[test]
fn refuses_invalid_object_methods_listeners_and_handle_placements() {
    for (suffix, code, fix) in [
        ("#[rex::object] impl Wrong { pub fn make() {} }", "REX0111", "&self"),
        ("#[rex::object] impl Wrong { pub fn change(&mut self) {} }", "REX0111", "&self"),
        ("#[rex::object] impl Wrong { pub fn change(self) {} }", "REX0111", "&self"),
        ("#[rex::object] impl Wrong { #[rex(get)] pub async fn value(&self) -> u32 { 0 } }", "REX0108", "remove"),
        ("#[rex::object] impl Wrong { pub fn dispose(&self) {} }", "REX0303", "rename"),
        ("#[rex::listener] trait Wrong { fn changed(&self); }", "REX0111", "Send + Sync"),
        ("#[rex::listener] trait Wrong: Send + Sync { fn changed(&self) -> u32; }", "REX0111", "return type"),
        ("#[rex::listener] trait Wrong: Send + Sync { async fn changed(&self); }", "REX0111", "remove async"),
        ("#[rex::listener] trait Wrong: Send + Sync { fn changed<T>(&self, value: T); }", "REX0111", "concrete"),
        ("#[rex::module] impl Values { pub fn put(value: Item) {} }", "REX0219", "Arc<Object>"),
        (
            "#[rex::module] impl Values { pub fn put(values: HashMap<String, Arc<Item>>) {} }",
            "REX0219",
            "list of records",
        ),
        ("#[rex::module] impl Values { pub fn put(signal: Option<Box<dyn Signal>>) {} }", "REX0219", "separately"),
        ("#[rex::module] impl Values { pub fn get() -> Box<dyn Signal> { todo!() } }", "REX0219", "separately"),
        ("#[derive(rex::Record)] struct Bad { signal: Box<dyn Signal> }", "REX0201", "separately"),
        ("#[derive(rex::Union)] enum Bad { Active { item: Item } }", "REX0219", "Arc<Object>"),
    ] {
        let source = format!("{OBJECT}\n{LISTENER}\n{suffix}");
        let manifest = scratch("invalid", &source);
        let detail = project::generate(&manifest, false).unwrap_err();
        assert!(detail.contains(code) && detail.contains("src/lib.rs") && detail.contains(fix), "{detail}");
        std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
    }
}

#[test]
fn lookup_sends_expected_object_members_only_on_fingerprint_mismatch() {
    let output = Command::new(std::env::var_os("NODE").unwrap_or_else(|| "node".into()))
        .current_dir(fixture())
        .arg("lookup.mjs")
        .output()
        .expect("run Node");
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
}
