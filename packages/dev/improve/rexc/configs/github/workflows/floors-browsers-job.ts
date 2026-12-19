import { checkoutStep, setupBunStep, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";

/** Headless browser Wasm floors (Chromium, Firefox, WebKit) via Playwright + mitata on Linux. */
export const floorsBrowsersJob = {
  name: "Floors: Browsers (Playwright + mitata)",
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
      name: "Install Playwright browsers and build wasm modules",
      "working-directory": "floors/js",
      run: sh`
        bun install --frozen-lockfile
        npx playwright install --with-deps chromium firefox webkit
        mkdir -p build
        clang --target=wasm32 -O3 -nostdlib -fno-builtin -Wl,--no-entry -Wl,--export-dynamic -Wl,--import-undefined \
          -Wl,--initial-memory=16777216 wasm/floor.c -o build/floor.wasm
        wat2wasm wasm/jsstring.wat -o build/jsstring.wasm
        wat2wasm wasm/tiny.wat -o build/tiny.wasm
      `,
    },
    {
      name: "Run Chromium, Firefox and WebKit Wasm benchmarks",
      "working-directory": "floors/js",
      run: sh`
        TRIALS="\${{ inputs.trials || '3' }}"
        node run.mjs --suite=browsers --browsers=chromium,firefox,webkit --trials="$TRIALS" --out-dir=results/ci-browsers
        for f in results/ci-browsers/wasm-chromium.md results/ci-browsers/wasm-firefox.md results/ci-browsers/wasm-webkit.md; do
          [ -f "$f" ] && cat "$f" >> "$GITHUB_STEP_SUMMARY"
        done
      `,
    },
    uploadArtifactStep("floors-browsers", "floors/js/results/ci-browsers"),
  ],
};
