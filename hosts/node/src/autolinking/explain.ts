// Autolinking and link-runtime diagnostic codes (`rex explain REX05xx`).
const EXPLANATIONS: Record<string, string> = {
  REX0501:
    "A Rex Kotlin or Swift module ran before rex_autolink::start() registered Rust implementations. In app-owned mode call rex_autolink::start() from JNI_OnLoad before RexLink loads; Rex does not hook every module entry point to print this at runtime.",
  REX0503:
    "rex-module.config.json declares android.libraries on Apple-only autolinking. Extra native libraries beside the main module crate are Android-only in Rex 0.3.",
};

export function explainAutolinking(code: string): string | undefined {
  return EXPLANATIONS[code];
}