// Autolinking and link-runtime diagnostic codes (`rexc explain REXC05xx`).
const EXPLANATIONS: Record<string, string> = {
  REXC0501:
    "A Rexc Kotlin or Swift module ran before rexc_autolink::start() registered Rust implementations. In app-owned mode call rexc_autolink::start() from JNI_OnLoad before RexcLink loads; Rexc does not hook every module entry point to print this at runtime.",
  REXC0504:
    "A service (#[rexc::service]) in a crate the app links has no provider on a platform it covers. Exactly one linked crate provides each service on each of its platforms: a module crate, a link.crates entry, or a crate in their dependency closure. Add #[rexc::provide] on `impl Service for Type` in such a crate (the type implements Default), add the crate that has one to link.crates, or declare the service #[rexc::service(optional)] and reach it with rexc::try_service. A test library (--module) and the Node add-on report this as a warning, and the call fails with ERR_REXC_NO_SERVICE.",
  REXC0505:
    "Two linked crates provide one service on one platform. Rexc installs one provider per service: remove one #[rexc::provide], or limit each to its platforms with #[rexc::provide(android)], #[rexc::provide(apple)] or #[rexc::provide(web)].",
  REXC0506:
    "A provider (#[rexc::provide] impl Service for Type) names a service that no linked crate declares. Rexc finds the service by the crate the trait comes from: link that crate (as a dependency of a linked crate or in link.crates), run rexc generate in it so its rexc.json lists the service, and name the trait by its path or import it by name (not through a glob or a rename).",
  REXC0503:
    "expo-module.config.json's \"rexc\" key declares android.libraries on Apple-only autolinking. Extra native libraries beside the main module crate are Android-only in Rexc 0.3.",
  REXC0502:
    "The app owns the shipped native library and that crate is a member of the app's Cargo workspace. Rexc builds the owner in that workspace (not a synthetic .rexc/native workspace), so the workspace root must list the generated link crate at rexc.link.dir as a [workspace] member, and define [patch.crates-io] for every Rexc crate the link crate needs (usually under node_modules/@improvelabs/rexc/crates). Run rexc autolinking link after install to materialize the link crate, then fix whatever rexc autolinking verify reports before cargo check --workspace.",
};

export function explainAutolinking(code: string): string | undefined {
  return EXPLANATIONS[code];
}