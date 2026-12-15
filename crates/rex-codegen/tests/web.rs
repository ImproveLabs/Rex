use rex_codegen::project;
use std::collections::BTreeMap;

fn generated(test: &str, source: &str) -> BTreeMap<String, String> {
    let dir = std::env::temp_dir().join(format!("rex-web-{test}-{}", std::process::id()));
    std::fs::create_dir_all(dir.join("src")).unwrap();
    let manifest = dir.join("Cargo.toml");
    std::fs::write(&manifest, "[package]\nname = \"sample\"\nversion = \"0.1.0\"\nedition = \"2021\"\n[workspace]\n")
        .unwrap();
    std::fs::write(dir.join("src/lib.rs"), source).unwrap();
    let files = project::files(&project::read(&manifest).unwrap()).unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    files
}

#[test]
fn containers_cast_to_the_declared_output_type() {
    let files = generated(
        "containers",
        r#"
        #[derive(rex::Record)]
        struct OwnerUsageRow { count: Option<i32> }
        #[rex::module]
        impl Usage {
            pub fn extension_usage() -> HashMap<String, OwnerUsageRow> { todo!() }
            pub fn owners() -> Vec<Option<OwnerUsageRow>> { todo!() }
            pub fn nested() -> Option<HashMap<String, Vec<Option<OwnerUsageRow>>>> { todo!() }
        }
    "#,
    );
    let web = &files["typescript/Usage.gen.web.ts"];
    for expected in
        ["Record<string, OwnerUsageRow>", "(OwnerUsageRow | null)[]", "Record<string, (OwnerUsageRow | null)[]> | null"]
    {
        assert!(web.contains(&format!("return (__out as {expected});")), "{web}");
    }
}

#[test]
fn listener_stub_throws_before_invoking_wasm() {
    let files = generated(
        "listener",
        r#"
        #[rex::listener]
        trait LiveMountListener: Send + Sync { fn changed(&self); }
        #[rex::object]
        impl View { pub fn mount(&self, owner: i32, listener: Arc<dyn LiveMountListener>) {} }
        #[rex::module]
        impl Views { pub fn view() -> Arc<View> { todo!() } }
    "#,
    );
    let web = &files["typescript/View.gen.web.ts"];
    let mount = web.lines().find(|line| line.contains("mount(")).unwrap();
    assert!(mount.contains(") { throw Object.assign") && mount.contains("ERR_REX_UNSUPPORTED_PLATFORM"), "{mount}");
    assert!(!mount.contains("call("));
}

#[test]
fn imports_types_used_only_in_casts() {
    let files = generated(
        "casts",
        r#"
        #[derive(rex::Record)]
        struct LiveViewOwner { id: String }
        #[rex::object]
        impl View { pub fn placement(&self) -> LiveViewOwner { todo!() } }
        #[rex::module]
        impl Views { pub fn view() -> Arc<View> { todo!() } }
        #[rex::module(web = "Platform")]
        trait Owners { fn placement(&self) -> Option<LiveViewOwner>; }
    "#,
    );
    for name in ["View", "Owners"] {
        let web = &files[&format!("typescript/{name}.gen.web.ts")];
        assert!(web.lines().any(|line| line.starts_with("import type {") && line.contains("LiveViewOwner")), "{web}");
    }
}

#[test]
fn typescript_files_have_one_final_newline() {
    let manifest = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../rex-web-fixture/Cargo.toml");
    let files = project::files(&project::read(&manifest).unwrap()).unwrap();
    for (name, text) in files.iter().filter(|(name, _)| name.ends_with(".ts")) {
        assert_eq!(text, &format!("{}\n", text.trim_end()), "{name}");
    }
    project::generate(&manifest, true).unwrap();
}

#[test]
fn nested_handles_import_their_object_wrappers() {
    let files = generated(
        "nested",
        r#"
        #[rex::object]
        impl View { pub fn show(&self) {} }
        #[derive(rex::Record)]
        struct Row { view: Arc<View> }
        #[derive(rex::Union)]
        enum State { Empty, Visible { rows: Vec<Option<Row>> } }
        #[rex::module]
        impl Views { pub fn echo(state: State) -> State { todo!() } }
    "#,
    );
    let web = &files["typescript/Views.gen.web.ts"];
    for snippet in [
        "import { encodeView, decodeView }",
        "encodeView(value.view)",
        "decodeView(value.view)",
        "encodeRow(item)",
        "decodeRow(item)",
    ] {
        assert!(web.contains(snippet), "{web}");
    }
}

#[test]
fn web_spec_resolves_custom_typescript_output() {
    let dir = std::env::temp_dir().join(format!("rex-web-layout-{}", std::process::id()));
    std::fs::create_dir_all(dir.join("src")).unwrap();
    let manifest = dir.join("Cargo.toml");
    std::fs::write(
        &manifest,
        r#"
        [package]
        name = "layout"
        version = "0.1.0"
        edition = "2021"
        [package.metadata.rex]
        typescript-dir = "src/generated"
        [workspace]
    "#,
    )
    .unwrap();
    std::fs::write(
        dir.join("src/lib.rs"),
        r#"
        #[derive(rex::Record)]
        struct Location { x: i32 }
        #[rex::module(web = "Platform")]
        trait MapView { fn move_to(&self, point: &Location) -> Location; }
    "#,
    )
    .unwrap();
    project::generate(&manifest, false).unwrap();
    project::generate(&manifest, true).unwrap();
    let check = std::process::Command::new(std::env::var_os("TSC").unwrap_or_else(|| "tsc".into()))
        .current_dir(&dir)
        .args([
            "--noEmit",
            "--strict",
            "--module",
            "ESNext",
            "--moduleResolution",
            "bundler",
            "generated/web/MapViewSpec.ts",
        ])
        .output()
        .expect("run tsc");
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        check.status.success(),
        "{}{}",
        String::from_utf8_lossy(&check.stdout),
        String::from_utf8_lossy(&check.stderr)
    );
}
