import flatcap from "eslint-plugin-flatcap";
import { defineConfig } from "vite-plus";

/**
 * The Flatcap workspace is `packages/`. The other top-level trees keep their own tooling (Cargo, Gradle,
 * SwiftPM, and `hosts/node`'s own Bun package), as do Rexc's Android sources in `packages/` (Gradle), and `repos/`
 * and `repos.gen/` are upstream code.
 */
const notWorkspace = [
  ".claude/**",
  ".github/**",
  "packages/dev/improve/rexc/android/**",
  "crates/**",
  "hosts/**",
  "repos/**",
  "repos.gen/**",
  "rexc-apple/**",
  "scripts/**",
  "**/__tests__/fixtures/**",
];

export default defineConfig({
  fmt: {
    ignorePatterns: [...notWorkspace, "**/*.md", "**/*.patch"],
  },
  lint: {
    ...flatcap.configs.oxlint,
    ignorePatterns: notWorkspace,
    options: { typeAware: true, typeCheck: true },
  },
});
