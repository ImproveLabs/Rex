//! By default, `#[rexc::module]` compiles in any `.rs` file of a crate. When `[package.metadata.rexc] module-file`
//! or `[workspace.metadata.rexc] module-file` is configured, `#[rexc::module]` inside the library source tree must
//! live in that file (while `tests/`, `__tests__/`, `examples/`, `benches/`, `build.rs`, `target/`, `generated/`, and
//! `OUT_DIR` remain exempt).

use std::path::{Path, PathBuf};
use std::process::Command;

fn rexc() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../rexc")
}

fn write(path: &Path, contents: &str) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, contents).unwrap();
}

fn manifest(rexc: &Path) -> String {
    format!(
        "[package]\nname = \"rexc-file-probe\"\nversion = \"0.0.0\"\nedition = \"2021\"\npublish = false\n\
         [workspace]\n[dependencies]\nrexc = {{ path = \"{}\" }}\n\
         [dev-dependencies]\nrexc = {{ path = \"{}\" }}\n",
        rexc.display(),
        rexc.display()
    )
}

fn manifest_with(rexc: &Path, extra: &str) -> String {
    format!("{}{extra}", manifest(rexc))
}

fn cargo(dir: &Path, args: &[&str]) -> std::process::Output {
    Command::new("cargo")
        .args(args)
        .arg("--offline")
        .arg("--manifest-path")
        .arg(dir.join("Cargo.toml"))
        .env("CARGO_TERM_COLOR", "never")
        .output()
        .expect("cargo")
}

const MISPLACED: &str = r#"
#[rexc::module(kotlin = "probe.No", swift = "No")]
pub trait No { fn go(&self); }

pub struct Store;
#[rexc::module]
impl Store { pub fn go() {} }
"#;

#[test]
fn without_module_file_any_feature_named_file_compiles() {
    let dir = std::env::temp_dir().join(format!("rexc-file-probe-any-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let rexc = rexc();
    write(&dir.join("Cargo.toml"), &manifest(&rexc));
    write(&dir.join("src/lib.rs"), "mod clipboard_host;\npub use clipboard_host::*;\n");
    write(&dir.join("src/clipboard_host.rs"), MISPLACED);
    let ok = cargo(&dir, &["check"]);
    let stderr = String::from_utf8_lossy(&ok.stderr);
    assert!(ok.status.success(), "{stderr}{}", String::from_utf8_lossy(&ok.stdout));
    let _ = std::fs::remove_dir_all(&dir);

    let root_dir = std::env::temp_dir().join(format!("rexc-file-probe-any-root-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root_dir);
    write(&root_dir.join("Cargo.toml"), &manifest_with(&rexc, "[lib]\npath = \"+.rs\"\n"));
    write(&root_dir.join("+.rs"), "mod clipboard_host;\nmod rexc;\npub use clipboard_host::*;\npub use rexc::*;\n");
    write(&root_dir.join("clipboard_host.rs"), MISPLACED);
    write(
        &root_dir.join("rexc.rs"),
        "#[rexc::module(kotlin = \"probe.Ready\", swift = \"Ready\")]\npub trait Ready { fn go(&self); }\n",
    );
    let ok = cargo(&root_dir, &["check"]);
    let stderr = String::from_utf8_lossy(&ok.stderr);
    assert!(ok.status.success(), "{stderr}{}", String::from_utf8_lossy(&ok.stdout));
    let _ = std::fs::remove_dir_all(&root_dir);
}

#[test]
fn configured_package_module_file_fails_outside_and_exempts_non_lib_targets() {
    let dir = std::env::temp_dir().join(format!("rexc-file-probe-pkg-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let rexc = rexc();
    write(
        &dir.join("Cargo.toml"),
        &manifest_with(&rexc, "[package.metadata.rexc]\nmodule-file = \"bindings.rs\"\n"),
    );
    write(&dir.join("src/lib.rs"), "mod misplaced;\n");
    write(&dir.join("src/misplaced.rs"), MISPLACED);
    let failed = cargo(&dir, &["check"]);
    let stderr = String::from_utf8_lossy(&failed.stderr);
    assert!(!failed.status.success(), "{stderr}");
    assert!(
        stderr.contains("REXC0113") && stderr.contains("src/bindings.rs") && stderr.contains("misplaced.rs"),
        "{stderr}"
    );
    assert!(stderr.matches("REXC0113").count() >= 2, "{stderr}");

    write(&dir.join("src/lib.rs"), "mod bindings;\npub use bindings::*;\n");
    let _ = std::fs::remove_file(dir.join("src/misplaced.rs"));
    write(
        &dir.join("src/bindings.rs"),
        r#"
        include!(concat!(env!("OUT_DIR"), "/generated.rs"));
        #[rexc::module(kotlin = "probe.Ready", swift = "Ready")]
        pub trait Ready { fn go(&self); }
        pub struct Store;
        #[rexc::module]
        impl Store { pub fn go() {} }
        "#,
    );
    write(
        &dir.join("build.rs"),
        r##"
        fn main() {
            let out = std::path::PathBuf::from(std::env::var("OUT_DIR").unwrap());
            std::fs::write(out.join("generated.rs"), "#[rexc::module(kotlin = \"probe.Generated\", swift = \"Generated\")]\npub trait Generated { fn go(&self); }\n").unwrap();
        }
        "##,
    );
    write(
        &dir.join("tests/allowed.rs"),
        "#[rexc::module(kotlin = \"probe.Tested\", swift = \"Tested\")]\npub trait Tested { fn go(&self); }\n#[test]\nfn holds() { let _ = Tested::NAME; }\n",
    );
    write(
        &dir.join("examples/allowed.rs"),
        "#[rexc::module(kotlin = \"probe.Example\", swift = \"Example\")]\npub trait Example { fn go(&self); }\nfn main() { let _ = Example::NAME; }\n",
    );
    write(
        &dir.join("benches/allowed.rs"),
        "#![allow(dead_code)]\n#[rexc::module(kotlin = \"probe.Benched\", swift = \"Benched\")]\npub trait Benched { fn go(&self); }\n",
    );
    let ok = cargo(&dir, &["check", "--all-targets"]);
    let stderr = String::from_utf8_lossy(&ok.stderr);
    assert!(ok.status.success(), "{stderr}{}", String::from_utf8_lossy(&ok.stdout));
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn configured_workspace_module_file_at_crate_root_exempts_non_lib_paths() {
    let ws = std::env::temp_dir().join(format!("rexc-file-probe-ws-root-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&ws);
    let rexc = rexc();
    write(
        &ws.join("Cargo.toml"),
        "[workspace]\nmembers = [\"member\"]\n\n[workspace.metadata.rexc]\nmodule-file = \"rexc.rs\"\n",
    );
    let dir = ws.join("member");
    write(
        &dir.join("Cargo.toml"),
        &format!(
            "[package]\nname = \"rexc-file-probe\"\nversion = \"0.0.0\"\nedition = \"2021\"\npublish = false\n\
             [lib]\npath = \"+.rs\"\n\n[[test]]\nname = \"dunder\"\npath = \"__tests__/allowed.rs\"\n\
             [dependencies]\nrexc = {{ path = \"{}\" }}\n\
             [dev-dependencies]\nrexc = {{ path = \"{}\" }}\n",
            rexc.display(),
            rexc.display()
        ),
    );
    write(&dir.join("+.rs"), "mod misplaced;\n");
    write(&dir.join("misplaced.rs"), MISPLACED);
    let failed = cargo(&ws, &["check", "-p", "rexc-file-probe"]);
    let stderr = String::from_utf8_lossy(&failed.stderr);
    assert!(!failed.status.success(), "{stderr}");
    assert!(
        stderr.contains("REXC0113") && stderr.contains("belongs in rexc.rs") && stderr.contains("misplaced.rs"),
        "{stderr}"
    );

    let _ = std::fs::remove_file(dir.join("misplaced.rs"));
    write(&dir.join("+.rs"), "mod rexc;\npub use rexc::*;\n");
    write(
        &dir.join("rexc.rs"),
        r#"
        include!("generated/allowed.rs");
        #[rexc::module(kotlin = "probe.Ready", swift = "Ready")]
        pub trait Ready { fn go(&self); }
        pub struct Store;
        #[rexc::module]
        impl Store { pub fn go() {} }
        "#,
    );
    write(
        &dir.join("generated/allowed.rs"),
        "#[rexc::module(kotlin = \"probe.Generated\", swift = \"Generated\")]\npub trait Generated { fn go(&self); }\n",
    );
    write(&dir.join("build.rs"), "fn main() {}\n");
    write(
        &dir.join("tests/allowed.rs"),
        "#[rexc::module(kotlin = \"probe.Tested\", swift = \"Tested\")]\npub trait Tested { fn go(&self); }\n#[test]\nfn holds() { let _ = Tested::NAME; }\n",
    );
    write(
        &dir.join("__tests__/allowed.rs"),
        "#[rexc::module(kotlin = \"probe.Dunder\", swift = \"Dunder\")]\npub trait Dunder { fn go(&self); }\n#[test]\nfn holds() { let _ = Dunder::NAME; }\n",
    );
    let ok = cargo(&ws, &["check", "-p", "rexc-file-probe", "--all-targets"]);
    let stderr = String::from_utf8_lossy(&ok.stderr);
    assert!(ok.status.success(), "{stderr}{}", String::from_utf8_lossy(&ok.stdout));
    let _ = std::fs::remove_dir_all(&ws);
}
