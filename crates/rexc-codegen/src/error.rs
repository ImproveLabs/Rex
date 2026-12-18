/// A whole-crate error in rustc's form, as a declaration's error is printed (REXC.md section 8):
/// `` error[CODE]: `place`: message ``, then `   = help: ...`.
pub(crate) fn coded(code: &str, place: &str, message: impl std::fmt::Display, help: impl std::fmt::Display) -> String {
    format!("error[{code}]: `{place}`: {message}\n   = help: {help}")
}
