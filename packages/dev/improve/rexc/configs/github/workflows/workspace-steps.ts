import { checkoutStep, installDependenciesStep, setupVitePlusStep, type StepProps } from "wac-fest";

/**
 * Checks out Rexc with its submodules (`repos/`) and installs the workspace, whose `postinstall` writes the patched
 * upstream repositories to `repos.gen/` (UPSTREAM.md): RexcMacros builds `repos.gen/expo-modules-macros`, the
 * Android build's root is `repos.gen/expo-modules-v2-android`, and the npm package carries sources and licenses from
 * both. `tools` are steps that set up tools, run before the install.
 */
export function workspaceSteps(tools: readonly StepProps[] = []): StepProps[] {
  return [
    checkoutStep({ with: { submodules: true } }),
    ...tools,
    setupVitePlusStep(),
    installDependenciesStep({ name: "Install the workspace and patch the upstream repositories" }),
  ];
}
