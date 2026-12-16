// Autolinking and link-runtime diagnostic codes (`rex explain REX05xx`).
const EXPLANATIONS: Record<string, string> = {
  REX0501:
    "A Rex Kotlin or Swift module ran before rex_autolink::start() registered Rust implementations. In app-owned mode call rex_autolink::start() from JNI_OnLoad before RexLink loads; Rex does not hook every module entry point to print this at runtime.",
  REX0504:
    "A service (#[rex::service]) in a crate the app links has no provider on a platform it covers. Exactly one linked crate provides each service on each of its platforms: a module crate, a link.crates entry, or a crate in their dependency closure. Add #[rex::provide] on `impl Service for Type` in such a crate (the type implements Default), add the crate that has one to link.crates, or declare the service #[rex::service(optional)] and reach it with rex::try_service. A test library (--module) and the Node add-on report this as a warning, and the call fails with ERR_REX_NO_SERVICE.",
  REX0505:
    "Two linked crates provide one service on one platform. Rex installs one provider per service: remove one #[rex::provide], or limit each to its platforms with #[rex::provide(android)], #[rex::provide(apple)] or #[rex::provide(web)].",
  REX0506:
    "A provider (#[rex::provide] impl Service for Type) names a service that no linked crate declares. Rex finds the service by the crate the trait comes from: link that crate (as a dependency of a linked crate or in link.crates), run rex generate in it so its rex.json lists the service, and name the trait by its path or import it by name (not through a glob or a rename).",
  REX0503:
    "expo-module.config.json's \"rex\" key declares android.libraries on Apple-only autolinking. Extra native libraries beside the main module crate are Android-only in Rex 0.3.",
  REX0502:
    "The app owns the shipped native library and that crate is a member of the app's Cargo workspace. Rex builds the owner in that workspace (not a synthetic .rex/native workspace), so the workspace root must list the generated link crate at rex.link.dir as a [workspace] member, define [patch.rex] for every Rex crate the link crate needs (usually under node_modules/@improvelabs/rex/crates), and include .cargo/config.toml for the rex registry. Run rex autolinking link after install to materialize the link crate, then fix whatever rex autolinking verify reports before cargo check --workspace.",
};

export function explainAutolinking(code: string): string | undefined {
  return EXPLANATIONS[code];
}