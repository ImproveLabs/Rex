//! The names of the TypeScript files Rexc writes, from `typescript-file` in `[package.metadata.rexc]` or
//! `[workspace.metadata.rexc]`: a template with one `{name}` that ends in `.ts`, `{name}.gen.ts` unless set
//! (`-{name}.ts` writes `-Counter.ts`). `{name}` is a module's or object's name, `types` or `constants`. A web
//! file puts `.web` before the final `.ts`, the platform extension Metro resolves: `Counter.gen.web.ts`,
//! `-Counter.web.ts`.

use crate::coded;
use rexc_decl::codes::PACKAGE;

/// The template when none is set.
pub const DEFAULT: &str = "{name}.gen.ts";

/// Fails unless `template` has exactly one `{name}`, ends in `.ts` but not `.web.ts`, and names a file rather than a
/// path. `place` names where the template is set.
pub(crate) fn check(template: &str, place: &str) -> Result<(), String> {
    let problem = if template.matches("{name}").count() != 1 {
        Some("must hold `{name}` exactly once")
    } else if !template.ends_with(".ts") || template.ends_with(".d.ts") {
        Some("must end in `.ts`")
    } else if template.ends_with(".web.ts") {
        Some("must not end in `.web.ts`, which Rexc adds to web files")
    } else if template.contains(['/', '\\']) {
        Some("names a file, not a path: put the directory in `typescript-dir`")
    } else {
        None
    };
    match problem {
        Some(problem) => Err(coded(
            PACKAGE,
            place,
            format!("`typescript-file = {template:?}` {problem}"),
            "write a template such as `typescript-file = \"{name}.gen.ts\"` or `\"-{name}.ts\"`",
        )),
        None => Ok(()),
    }
}

/// The file of `name`: `Counter.gen.ts`.
pub(crate) fn file(template: &str, name: &str) -> String {
    template.replace("{name}", name)
}

/// The web file of `name`: `Counter.gen.web.ts`.
pub(crate) fn web_file(template: &str, name: &str) -> String {
    format!("{}.web.ts", stem(template, name))
}

/// How a file beside it imports `name`'s file, without the extension so that Metro picks the platform's:
/// `./Counter.gen`.
pub(crate) fn import(template: &str, name: &str) -> String {
    format!("./{}", stem(template, name))
}

/// How a file beside it imports `name`'s web file: `./Counter.gen.web.ts`.
pub(crate) fn web_import(template: &str, name: &str) -> String {
    format!("./{}", web_file(template, name))
}

fn stem(template: &str, name: &str) -> String {
    let file = file(template, name);
    file.strip_suffix(".ts").unwrap_or(&file).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert_eq!(file(DEFAULT, "Counter"), "Counter.gen.ts");
        assert_eq!(web_file(DEFAULT, "Counter"), "Counter.gen.web.ts");
        assert_eq!(import(DEFAULT, "types"), "./types.gen");
        assert_eq!(web_import(DEFAULT, "Watch"), "./Watch.gen.web.ts");
        assert_eq!(file("-{name}.ts", "Counter"), "-Counter.ts");
        assert_eq!(web_file("-{name}.ts", "Counter"), "-Counter.web.ts");
        assert_eq!(import("-{name}.ts", "types"), "./-types");
        assert_eq!(web_import("-{name}.ts", "Watch"), "./-Watch.web.ts");
    }

    #[test]
    fn checks() {
        assert!(check(DEFAULT, "here").is_ok());
        assert!(check("-{name}.ts", "here").is_ok());
        for bad in ["{name}.js", "{name}{name}.ts", "Counter.ts", "{name}.web.ts", "ts/{name}.ts", "{name}.d.ts"] {
            assert!(check(bad, "here").is_err(), "{bad}");
        }
    }
}
