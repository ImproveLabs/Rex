/**
 * expo-modules-v2-android (`repos/expo-modules-v2-android`): what Rexc changes in Expo's Modules API v2 for Android, by
 * area (`*-edits.ts`). Rexc's own files stay in `packages/dev/improve/rexc/android`; these edits only change upstream's
 * files, including the build scripts that add Rexc's directories to the modules that need them.
 *
 * Each edit replaces exact text inside one declaration that is selected by its syntax kind, so it touches nothing
 * else, and fails when upstream's text drifts (`@-/dev.improve.rexc.configs.patching.anchored-edits`).
 */
import { anchoredEdits } from "@-/dev.improve.rexc.configs.patching.anchored-edits";
import { API_EDITS } from "#api-edits";
import { BUILD_EDITS } from "#build-edits";
import { COMPILER_PLUGIN_EDITS } from "#compiler-plugin-edits";
import { GRADLE_PLUGIN_EDITS } from "#gradle-plugin-edits";
import { REACT_EDITS } from "#react-edits";

export default anchoredEdits("expo-modules-v2-android", {
  ...BUILD_EDITS,
  ...API_EDITS,
  ...COMPILER_PLUGIN_EDITS,
  ...GRADLE_PLUGIN_EDITS,
  ...REACT_EDITS,
});
