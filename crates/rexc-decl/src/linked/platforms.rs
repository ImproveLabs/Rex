use crate::{codes, Arg, Diagnostic, Result};

/// The platforms a service, provider or start hook is on: every one unless its attribute names some
/// (`#[rexc::service(android)]`). They are Rexc's backends: `android` (the JNI backend, which also serves Linux and
/// Windows), `apple` and `web` (wasm). Rexc writes the `cfg` for them, as for a member's `#[rexc(android)]`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Platforms {
    pub android: bool,
    pub apple: bool,
    pub web: bool,
}

impl Platforms {
    pub const ALL: Platforms = Platforms { android: true, apple: true, web: true };
    const NAMES: [&'static str; 3] = ["android", "apple", "web"];

    /// The platforms' names, in the order `android`, `apple`, `web`.
    pub fn names(self) -> Vec<&'static str> {
        Self::NAMES
            .into_iter()
            .zip([self.android, self.apple, self.web])
            .filter(|(_, on)| *on)
            .map(|(n, _)| n)
            .collect()
    }

    pub fn is_all(self) -> bool {
        self == Self::ALL
    }

    /// Reads the platform arguments among `args`, leaving the others to the caller. No platform named is every one.
    pub(crate) fn read(args: &[Arg]) -> Result<(Platforms, Vec<&Arg>)> {
        let mut named = Platforms { android: false, apple: false, web: false };
        let mut rest = Vec::new();
        for arg in args {
            let flag = match arg.name.as_str() {
                "android" => &mut named.android,
                "apple" => &mut named.apple,
                "web" => &mut named.web,
                _ => {
                    rest.push(arg);
                    continue;
                }
            };
            if arg.value.is_some() || *flag {
                return Err(Diagnostic::new(
                    codes::ATTRIBUTE,
                    arg.span,
                    format!("`{}` is a flag, named once", arg.name),
                )
                .help(format!("write `{}` alone", arg.name)));
            }
            *flag = true;
        }
        let none = !named.android && !named.apple && !named.web;
        Ok((if none { Platforms::ALL } else { named }, rest))
    }
}
