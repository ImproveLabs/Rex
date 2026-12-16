// Autolinking and link-runtime diagnostic codes (`rex explain REX05xx`).
const EXPLANATIONS: Record<string, string> = {
  REX0501:
    "A Rex Kotlin or Swift module ran before rex_autolink::start() registered Rust implementations. In app-owned mode call rex_autolink::start() from JNI_OnLoad before RexLink loads; Rex does not hook every module entry point to print this at runtime.",
  REX0503:
    "expo-module.config.json's \"rex\" key declares android.libraries on Apple-only autolinking. Extra native libraries beside the main module crate are Android-only in Rex 0.3.",
  REX0502:
    "The app owns the shipped native library and that crate is a member of the app's Cargo workspace. Rex builds the owner in that workspace (not a synthetic .rex/native workspace), so the workspace root must list the generated link crate at rex.link.dir as a [workspace] member, define [patch.rex] for every Rex crate the link crate needs (usually under node_modules/@improvelabs/rex/crates), and include .cargo/config.toml for the rex registry. Run rex autolinking link after install to materialize the link crate, then fix whatever rex autolinking verify reports before cargo check --workspace.",
};

export function explainAutolinking(code: string): string | undefined {
  return EXPLANATIONS[code];
}