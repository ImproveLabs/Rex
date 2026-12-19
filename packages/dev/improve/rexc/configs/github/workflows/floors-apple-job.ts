import { ACTIONS, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";
import { workspaceSteps } from "#workspace-steps";

/**
 * Runs Apple Rust <-> Swift floors (Divan + libmalloc allocation audit) alongside Rexc's own
 * `rexc-today` benchmarks, plus desktop Hermes JSI floors (macOS hermesvm.framework from Maven
 * Central). Uses `macos-26` (arm64) because `Task.immediate` requires the macOS 26 concurrency
 * runtime.
 */
export const floorsAppleJob = {
  name: "Floors: Apple (Divan) + Hermes",
  "runs-on": "macos-26",
  "timeout-minutes": 60,
  steps: [
    ...workspaceSteps([
      setupNodeStep("26"),
      { name: "Set up Xcode", uses: ACTIONS.setupXcode, with: { "xcode-version": "latest-stable" } },
      { name: "Set up Rust", uses: "dtolnay/rust-toolchain@stable" },
    ]),
    {
      name: "Build RexcAppleFixture (for same-runner rexc-today comparison)",
      "working-directory": "rexc-apple",
      run: "swift build -c release --product RexcAppleFixture",
    },
    {
      name: "Run Apple Divan floors + rexc-today",
      run: sh`
        TRIALS="\${{ inputs.trials || '3' }}"
        node floors/apple/run.mjs --trials="$TRIALS" --rexc-today --out-dir=results/ci
        cat floors/apple/results/ci/apple.md >> "$GITHUB_STEP_SUMMARY"
      `,
    },
    {
      name: "Build and run desktop Hermes floors",
      run: sh`
        TRIALS="\${{ inputs.trials || '3' }}"
        HERMES_FORCE_MAVEN_CENTRAL=1 floors/js/hermes/build.sh
        node floors/js/run.mjs --suite=hermes --trials="$TRIALS" --out-dir=results/ci-hermes
        cat floors/js/results/ci-hermes/hermes.md >> "$GITHUB_STEP_SUMMARY"
      `,
    },
    {
      name: "Stage Apple + Hermes artifacts",
      run: sh`
        mkdir -p staged-apple
        cp floors/apple/results/ci/*.json floors/apple/results/ci/*.md staged-apple/
        cp floors/js/results/ci-hermes/*.json floors/js/results/ci-hermes/*.md staged-apple/
      `,
    },
    uploadArtifactStep("floors-apple", "staged-apple"),
  ],
};
