import { checkoutStep, downloadArtifactStep, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";

/** Downloads every floor job's merged JSON results, writes a combined summary and case-ids.txt. */
export const floorsSummaryJob = {
  name: "Floors: Summary",
  needs: ["apple", "rust-callgrind", "hotspot", "art-emulator", "js", "browsers"],
  if: "always()",
  "runs-on": "ubuntu-24.04",
  "timeout-minutes": 10,
  steps: [
    checkoutStep(),
    setupNodeStep("26"),
    downloadArtifactStep("artifacts"),
    {
      name: "Combine suite summaries and emit case-ids.txt",
      run: sh`
        mkdir -p summary
        FILES=()
        for name in apple rust-callgrind hotspot art-emulator bun node hermes wasm-bun wasm-node wasm-chromium wasm-firefox wasm-webkit; do
          found="$(find artifacts -name "$name.json" | head -n 1)"
          if [ -n "$found" ]; then
            cp "$found" "summary/$name.json"
            FILES+=("summary/$name.json")
          fi
        done
        if [ "\${#FILES[@]}" -gt 0 ]; then
          node floors/scripts/aggregate.mjs summary --out-md summary/summary.md --case-ids summary/case-ids.txt "\${FILES[@]}"
          cat summary/summary.md >> "$GITHUB_STEP_SUMMARY"
        else
          echo "No floor suite JSON artifacts found." >> "$GITHUB_STEP_SUMMARY"
        fi
      `,
    },
    uploadArtifactStep("floors-summary", "summary"),
  ],
};
