// Autolinking and link-runtime diagnostic codes (`rex explain REX05xx`).
const EXPLANATIONS: Record<string, string> = {
  REX0501:
    "The Rex autolinking entry point was called more than once. Register modules and run start hooks only a single time per process (for example once from JNI_OnLoad or rex_link_start).",
  REX0502:
    "A Rex module was used before autolinking finished. Call the generated link crate's start API from your native entry point before loading Kotlin or Swift halves that talk to Rust.",
  REX0503:
    "rex-module.config.json declares android.libraries on Apple-only autolinking. Extra native libraries beside the main module crate are Android-only in Rex 0.3.",
};

export function explainAutolinking(code: string): string | undefined {
  return EXPLANATIONS[code];
}