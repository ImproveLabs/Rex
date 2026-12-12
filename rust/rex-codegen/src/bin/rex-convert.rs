//! rex-convert <manifest.json>... [--skip <Type>]... [--use <path>]...
//!
//! Prints the Rust declaration (`#[rex::module]` traits and types with Rex derives) of every module and type in the
//! Android manifests. A one-time tool for converting class-first modules; see `rex_codegen::convert`.
fn main() {
    let mut manifests = Vec::new();
    let mut skip = Vec::new();
    let mut uses = Vec::new();
    let mut arguments = std::env::args().skip(1);
    while let Some(argument) = arguments.next() {
        match argument.as_str() {
            "--skip" => skip.push(arguments.next().expect("--skip <Type>")),
            "--use" => uses.push(arguments.next().expect("--use <path>")),
            path => manifests.push(std::fs::read_to_string(path).unwrap_or_else(|e| panic!("{path}: {e}"))),
        }
    }
    let manifests: Vec<&str> = manifests.iter().map(String::as_str).collect();
    let skip: Vec<&str> = skip.iter().map(String::as_str).collect();
    let uses: Vec<&str> = uses.iter().map(String::as_str).collect();
    match rex_codegen::convert::convert(&manifests, &skip, &uses) {
        Ok(text) => print!("{text}"),
        Err(error) => {
            eprintln!("rex-convert: {error}");
            std::process::exit(1);
        }
    }
}
