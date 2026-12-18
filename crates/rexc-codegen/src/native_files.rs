//! The names of the Kotlin and Swift files Rexc writes, from `kotlin-file` and `swift-file` in
//! `[package.metadata.rexc]` or `[workspace.metadata.rexc]`: a template with one `{name}` that ends in `.kt` (Kotlin)
//! or `.swift` (Swift), `{name}.kt` and `{name}.swift` unless set (`-{name}.kt` writes `-CounterSpec.kt`). `{name}` is
//! the file's base name: `CounterSpec`, `Types`, `Callbacks`, `<Crate>Modules`, `<Crate>Types`, an error type's name.
//! Class and type names inside the files do not change.

use crate::coded;
use rexc_decl::codes::PACKAGE;

/// The Kotlin template when none is set.
pub const KOTLIN_DEFAULT: &str = "{name}.kt";
/// The Swift template when none is set.
pub const SWIFT_DEFAULT: &str = "{name}.swift";

/// A language Rexc writes native files in.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Native {
    Kotlin,
    Swift,
}

impl Native {
    /// The language's directory name in `generated/` and in a path of [`crate::files()`].
    pub(crate) fn language(self) -> &'static str {
        match self {
            Native::Kotlin => "kotlin",
            Native::Swift => "swift",
        }
    }

    /// The setting that holds the template.
    pub(crate) fn key(self) -> &'static str {
        match self {
            Native::Kotlin => "kotlin-file",
            Native::Swift => "swift-file",
        }
    }

    pub(crate) fn extension(self) -> &'static str {
        match self {
            Native::Kotlin => ".kt",
            Native::Swift => ".swift",
        }
    }

    pub(crate) fn default_template(self) -> &'static str {
        match self {
            Native::Kotlin => KOTLIN_DEFAULT,
            Native::Swift => SWIFT_DEFAULT,
        }
    }

    pub(crate) fn of(language: &str) -> Option<Native> {
        match language {
            "kotlin" => Some(Native::Kotlin),
            "swift" => Some(Native::Swift),
            _ => None,
        }
    }
}

/// Fails unless `template` has exactly one `{name}`, ends in the language's extension, and names a file rather than a
/// path. `place` names where the template is set.
pub(crate) fn check(native: Native, template: &str, place: &str) -> Result<(), String> {
    let key = native.key();
    let problem = if template.matches("{name}").count() != 1 {
        Some("must hold `{name}` exactly once".to_string())
    } else if !template.ends_with(native.extension()) {
        Some(format!("must end in `{}`", native.extension()))
    } else if template.contains(['/', '\\']) {
        Some(format!("names a file, not a path: put the directory in `{}-dir`", native.language()))
    } else {
        None
    };
    match problem {
        Some(problem) => Err(coded(
            PACKAGE,
            place,
            format!("`{key} = {template:?}` {problem}"),
            format!(
                "write a template such as `{key} = \"{}\"` or `\"-{{name}}{}\"`",
                native.default_template(),
                native.extension()
            ),
        )),
        None => Ok(()),
    }
}

/// The file of `name`: `CounterSpec.kt`.
pub(crate) fn file(template: &str, name: &str) -> String {
    template.replace("{name}", name)
}

/// Whether `file_name` is one `template` can write (for any name): what cleanup looks for in a directory that holds
/// hand-written files too.
pub(crate) fn matches(template: &str, file_name: &str) -> bool {
    let Some((prefix, suffix)) = template.split_once("{name}") else { return false };
    file_name.len() > prefix.len() + suffix.len() && file_name.starts_with(prefix) && file_name.ends_with(suffix)
}

/// Renames a path of [`crate::files()`] (`kotlin/<package path>/FooSpec.kt`, `swift/FooSpec.swift`) by the template:
/// the file's base name, without the extension, is `{name}`.
pub(crate) fn apply(path: &str, kotlin: &str, swift: &str) -> String {
    let (language, rest) = path.split_once('/').unwrap_or(("", path));
    let Some(native) = Native::of(language) else { return path.to_string() };
    let template = if native == Native::Kotlin { kotlin } else { swift };
    let (directory, name) = rest.rsplit_once('/').map_or(("", rest), |(directory, name)| (directory, name));
    let name = file(template, name.strip_suffix(native.extension()).unwrap_or(name));
    match directory {
        "" => format!("{language}/{name}"),
        directory => format!("{language}/{directory}/{name}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names() {
        assert_eq!(file(KOTLIN_DEFAULT, "FooSpec"), "FooSpec.kt");
        assert_eq!(apply("kotlin/a/b/FooSpec.kt", "-{name}.kt", SWIFT_DEFAULT), "kotlin/a/b/-FooSpec.kt");
        assert_eq!(apply("swift/FooSpec.swift", KOTLIN_DEFAULT, "-{name}.swift"), "swift/-FooSpec.swift");
        assert_eq!(apply("typescript/Foo.gen.ts", "-{name}.kt", "-{name}.swift"), "typescript/Foo.gen.ts");
        assert!(matches("-{name}.kt", "-FooSpec.kt"));
        assert!(!matches("-{name}.kt", "FooSpec.kt"));
        assert!(!matches("-{name}.kt", "-.kt"));
    }

    #[test]
    fn checks() {
        assert!(check(Native::Kotlin, KOTLIN_DEFAULT, "here").is_ok());
        assert!(check(Native::Swift, "-{name}.swift", "here").is_ok());
        for bad in ["{name}.java", "{name}{name}.kt", "Counter.kt", "k/{name}.kt", "{name}.swift"] {
            assert!(check(Native::Kotlin, bad, "here").is_err(), "{bad}");
        }
        assert!(check(Native::Swift, "{name}.kt", "here").is_err());
    }
}
