//! The project reader on crates laid out on disk.

use rex_codegen::project;
use std::path::{Path, PathBuf};

fn write(path: &Path, text: &str) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, text).unwrap();
}

fn scratch(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("rex-codegen-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    dir
}

#[test]
fn a_path_dependency_that_is_a_proc_macro_crate_is_skipped() {
    let dir = scratch("proc-macro-dependency");
    write(
        &dir.join("door-derive/Cargo.toml"),
        "[package]\nname = \"door-derive\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[lib]\nproc-macro = true\n\n[workspace]\n",
    );
    write(&dir.join("door-derive/src/lib.rs"), "");
    write(
        &dir.join("door/Cargo.toml"),
        "[package]\nname = \"door\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[dependencies]\ndoor-derive = { path = \"../door-derive\" }\n\n[workspace]\n",
    );
    write(
        &dir.join("door/src/lib.rs"),
        "#[rex::module(kotlin = \"a.DoorModule\")]\npub trait Door {\n    fn open(&self, wide: bool) -> bool;\n}\n",
    );
    let project = project::read(&dir.join("door/Cargo.toml")).unwrap();
    assert_eq!(project.declarations.modules[0].name, "Door");
    assert!(project.dependencies.is_empty());
    // The crate itself still needs a library.
    let error = project::read(&dir.join("door-derive/Cargo.toml")).err().unwrap();
    assert!(error.ends_with("no library target"), "{error}");
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn a_path_dependency_is_read_once_and_only_as_a_normal_dependency() {
    let dir = scratch("dependency-kinds");
    let types = "#[derive(rex::Record)]\npub struct Hinge {\n    pub angle: f64,\n}\n";
    for (name, source) in [("hinge", types), ("frame", "#[derive(rex::Record)]\npub struct Frame {\n    pub width: f64,\n}\n")] {
        write(
            &dir.join(format!("{name}/Cargo.toml")),
            &format!("[package]\nname = \"{name}\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[workspace]\n"),
        );
        write(&dir.join(format!("{name}/src/lib.rs")), source);
    }
    write(
        &dir.join("door/Cargo.toml"),
        "[package]\nname = \"door\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[dependencies]\nhinge = { path = \"../hinge\" }\n\n[dev-dependencies]\nhinge = { path = \"../hinge\", features = [] }\nframe = { path = \"../frame\" }\n\n[workspace]\n",
    );
    write(
        &dir.join("door/src/lib.rs"),
        "#[rex::module(kotlin = \"a.DoorModule\")]\npub trait Door {\n    fn swing(&self, hinge: &Hinge) -> bool;\n}\n",
    );
    let project = project::read(&dir.join("door/Cargo.toml")).unwrap();
    let names: Vec<&str> = project.dependencies.iter().map(|d| d.name.as_str()).collect();
    assert_eq!(names, ["hinge"]);
    project::files(&project).unwrap();
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn registration_lists_each_package_s_modules_and_every_apple_module() {
    let dir = scratch("registration");
    write(
        &dir.join("door_bell/Cargo.toml"),
        "[package]\nname = \"door_bell\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[workspace]\n",
    );
    write(
        &dir.join("door_bell/src/lib.rs"),
        "#[rex::module(kotlin = \"a.DoorModule\", swift = \"Door\")]\npub trait Door {\n    fn open(&self) -> bool;\n}\n\n\
         #[rex::module(kotlin = \"b.BellModule\")]\npub trait Bell {\n    fn ring(&self);\n}\n\n\
         #[rex::module(kotlin = \"a.LockModule\", swift = \"Lock\", rust_only)]\npub trait Lock {\n    fn turn(&self);\n}\n",
    );
    let files = project::files(&project::read(&dir.join("door_bell/Cargo.toml")).unwrap()).unwrap();
    let a = &files["kotlin/a/DoorBellModules.kt"];
    assert!(a.contains("package a\n"), "{a}");
    assert!(a.contains("    implementing<DoorSpec>(DoorModule::class.java),\n    implementing<LockSpec>(LockModule::class.java),\n"), "{a}");
    assert!(!a.contains("BellSpec"), "{a}");
    assert!(files["kotlin/b/DoorBellModules.kt"].contains("    implementing<BellSpec>(BellModule::class.java),\n  )"));
    let swift = &files["swift/DoorBellModules.swift"];
    assert!(swift.contains("    [\n      _rexVTable_Door(),\n      _rexVTable_Lock(),\n    ]\n"), "{swift}");
    let _ = std::fs::remove_dir_all(&dir);
}
