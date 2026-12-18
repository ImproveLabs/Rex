//! rexc-codegen generate [--manifest-path <Cargo.toml>]... [--package <name>] [--declared-only]
//! rexc-codegen check [--manifest-path <Cargo.toml>]... [--package <name>] [--declared-only]
//! rexc-codegen explain <REXCnnnn>
//!
//! `generate` writes the crate's `generated/` folder from its declarations (REXC.md section 7); `check` writes nothing
//! and fails naming the files that differ and the declarations that changed them. `--package` picks a member of the
//! workspace `--manifest-path` names. With `--declared-only`, a crate with no library or nothing declared in it is
//! passed over without a word, as `rexc generate --all` does for the crates it finds in the app's Cargo workspace.
//! Several `--manifest-path`s are done in one process, which runs `cargo metadata` once per workspace: their crates are
//! read and rendered in parallel, then written and reported in the order given. Each written file is then named from
//! the crate's directory, and every crate that fails is reported before the exit.
//! `explain` prints what an error code means and how to fix it.
use rayon::prelude::*;
use std::collections::BTreeMap;
use std::path::PathBuf;

macro_rules! generate_usage {
    () => {
        "rexc-codegen generate|check [--manifest-path <Cargo.toml>]... [--package <name>] [--declared-only]"
    };
}

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    if let Some(command @ ("generate" | "check")) = arguments.first().map(String::as_str) {
        let usage = concat!("usage: ", generate_usage!());
        let (mut manifests, mut package, mut declared_only) = (Vec::<PathBuf>::new(), None, false);
        let mut rest = arguments.iter().skip(1);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--manifest-path" => manifests.push(rest.next().unwrap_or_else(|| fail(2, usage)).into()),
                "--package" | "-p" => package = Some(rest.next().unwrap_or_else(|| fail(2, usage))),
                "--declared-only" => declared_only = true,
                _ => fail(2, usage),
            }
        }
        if manifests.is_empty() {
            manifests.push("Cargo.toml".into());
        }
        rexc_codegen::project::share_metadata();
        if let Some(package) = package {
            let [manifest] = manifests.as_mut_slice() else { fail(2, "--package picks a member of one workspace") };
            *manifest = rexc_codegen::project::manifest_of(manifest, package).unwrap_or_else(|error| fail(1, &error));
        }
        let (check, several) = (command == "check", manifests.len() > 1);
        // Each thread reads a crate that many others depend on once; the main thread's stack size, for deep sources.
        let pool =
            rayon::ThreadPoolBuilder::new().stack_size(8 << 20).build().unwrap_or_else(|e| fail(1, &e.to_string()));
        let plans: Vec<_> = pool.install(|| {
            manifests
                .par_iter()
                .map(|manifest| {
                    rexc_codegen::project::share_metadata();
                    match declared_only {
                        true => rexc_codegen::project::plan_declared(manifest, check),
                        false => rexc_codegen::project::plan(manifest, check).map(Some),
                    }
                })
                .collect()
        });
        let (mut failed, mut written) = (false, BTreeMap::new());
        for (manifest, plan) in manifests.iter().zip(plans) {
            let generated = plan.and_then(|plan| plan.map_or(Ok(Vec::new()), |plan| plan.apply(&mut written)));
            match generated {
                Ok(changed) if several => {
                    let crate_dir = manifest.parent().unwrap_or(manifest);
                    for path in changed {
                        println!("wrote {}", crate_dir.join(path).display());
                    }
                }
                Ok(changed) => {
                    for path in changed {
                        println!("wrote {path}");
                    }
                }
                Err(error) => {
                    report(&error);
                    failed = true;
                }
            }
        }
        std::process::exit(i32::from(failed));
    }
    if arguments.first().map(String::as_str) == Some("explain") {
        let [_, code] = arguments.as_slice() else { fail(2, "usage: rexc-codegen explain <REXCnnnn>") };
        match rexc_decl::codes::describe(&code.to_uppercase()) {
            Some(description) => println!("{}: {description}", code.to_uppercase()),
            None => fail(1, &format!("{code} is not a Rexc error code: they run REXC0100 to REXC0403")),
        }
        return;
    }
    fail(2, concat!("usage: ", generate_usage!(), " | explain <REXCnnnn>"))
}

fn report(message: &str) {
    // An error with a code is already in rustc's form.
    match message.contains("error[REXC") {
        true => eprintln!("{message}"),
        false => eprintln!("rexc-codegen: {message}"),
    }
}

fn fail(code: i32, message: &str) -> ! {
    report(message);
    std::process::exit(code)
}
