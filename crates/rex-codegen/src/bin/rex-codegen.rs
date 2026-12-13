//! rex-codegen generate [--manifest-path <Cargo.toml>] [--package <name>]
//! rex-codegen check [--manifest-path <Cargo.toml>] [--package <name>]
//! rex-codegen explain <REXnnnn>
//!
//! `generate` writes the crate's `generated/` folder from its declarations (REX.md section 7); `check` writes nothing
//! and fails naming the files that differ and the declarations that changed them. `--package` picks a member of the
//! workspace `--manifest-path` names. `explain` prints what an error code means and how to fix it.
fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    if let Some(command @ ("generate" | "check")) = arguments.first().map(String::as_str) {
        let usage = "usage: rex-codegen generate|check [--manifest-path <Cargo.toml>] [--package <name>]";
        let (mut manifest, mut package) = (std::path::PathBuf::from("Cargo.toml"), None);
        let mut rest = arguments.iter().skip(1);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--manifest-path" => manifest = rest.next().unwrap_or_else(|| fail(2, usage)).into(),
                "--package" | "-p" => package = Some(rest.next().unwrap_or_else(|| fail(2, usage))),
                _ => fail(2, usage),
            }
        }
        if let Some(package) = package {
            manifest = rex_codegen::project::manifest_of(&manifest, package).unwrap_or_else(|error| fail(1, &error));
        }
        match rex_codegen::project::generate(&manifest, command == "check") {
            Ok(changed) => {
                for path in changed {
                    println!("wrote {path}");
                }
                return;
            }
            Err(error) => fail(1, &error),
        }
    }
    if arguments.first().map(String::as_str) == Some("explain") {
        let [_, code] = arguments.as_slice() else { fail(2, "usage: rex-codegen explain <REXnnnn>") };
        match rex_decl::codes::describe(&code.to_uppercase()) {
            Some(description) => println!("{}: {description}", code.to_uppercase()),
            None => fail(1, &format!("{code} is not a Rex error code: they run REX0100 to REX0403")),
        }
        return;
    }
    fail(2, "usage: rex-codegen generate|check [--manifest-path <Cargo.toml>] [--package <name>] | explain <REXnnnn>")
}

fn fail(code: i32, message: &str) -> ! {
    // An error with a code is already in rustc's form.
    match message.contains("error[REX") {
        true => eprintln!("{message}"),
        false => eprintln!("rex-codegen: {message}"),
    }
    std::process::exit(code)
}
