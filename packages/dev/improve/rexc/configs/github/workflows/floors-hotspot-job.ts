import { checkoutStep, setupJavaStep, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";

/** HotSpot JVM JNI floor benchmarks using JMH 1.37 with `-prof gc` (bytes/op) and multiple forks. */
export const floorsHotspotJob = {
  name: "Floors: HotSpot JVM (JMH)",
  "runs-on": "ubuntu-24.04",
  "timeout-minutes": 45,
  steps: [
    checkoutStep(),
    setupJavaStep("17"),
    setupNodeStep("26"),
    {
      name: "Set up Gradle",
      uses: "gradle/actions/setup-gradle@v4",
      with: { "gradle-version": "8.11.1" },
    },
    {
      name: "Run HotSpot JMH benchmarks",
      run: sh`
        TRIALS="\${{ inputs.trials || '3' }}"
        node floors/android/jmh/run.mjs --forks="$TRIALS" --out-dir=results/ci
        cat floors/android/jmh/results/ci/hotspot.md >> "$GITHUB_STEP_SUMMARY"
      `,
    },
    uploadArtifactStep("floors-hotspot", "floors/android/jmh/results/ci"),
  ],
};
