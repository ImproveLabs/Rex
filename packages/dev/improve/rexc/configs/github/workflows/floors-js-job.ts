import { checkoutStep, setupBunStep, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";

/** Bun and Node native (Node-API, bun:ffi, V8 Fast API) and Wasm floors using mitata on Linux. */
export const floorsJsJob = {
  name: "Floors: Bun & Node (mitata)",
  "runs-on": "ubuntu-24.04",
  "timeout-minutes": 45,
  steps: [
    checkoutStep(),
    setupNodeStep("26"),
    setupBunStep("1.4.5"),
    {
      name: "Install clang, lld and wabt",
      run: "sudo apt-get update -qq && sudo apt-get install -y -qq clang lld wabt",
    },
    {
      name: "Install floors/js dependencies and build native/wasm modules",
      "working-directory": "floors/js",
      run: sh`
        bun install --frozen-lockfile
        SKIP_HERMES=1 ./build.sh
      `,
    },
    {
      name: "Run Bun, Node, wasm-bun and wasm-node suites",
      "working-directory": "floors/js",
      run: sh`
        TRIALS="\${{ inputs.trials || '3' }}"
        node run.mjs --suite=bun,node,wasm-bun,wasm-node --trials="$TRIALS" --out-dir=results/ci
        for f in results/ci/bun.md results/ci/node.md results/ci/wasm-bun.md results/ci/wasm-node.md; do
          [ -f "$f" ] && cat "$f" >> "$GITHUB_STEP_SUMMARY"
        done
      `,
    },
    uploadArtifactStep("floors-js", "floors/js/results/ci"),
  ],
};
