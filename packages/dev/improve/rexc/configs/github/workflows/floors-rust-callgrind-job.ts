import { ACTIONS, checkoutStep, setupNodeStep, sh, uploadArtifactStep } from "wac-fest";

/**
 * Deterministic Rust-side instruction counts (`Ir`) via `iai-callgrind` (Valgrind Callgrind) on
 * Linux x86_64. Immune to hosted VM clock jitter.
 */
export const floorsRustCallgrindJob = {
  name: "Floors: Rust Callgrind (Linux)",
  "runs-on": "ubuntu-24.04",
  "timeout-minutes": 30,
  steps: [
    checkoutStep(),
    setupNodeStep("26"),
    { name: "Set up Rust", uses: "dtolnay/rust-toolchain@stable" },
    {
      name: "Install Valgrind",
      run: "sudo apt-get update -qq && sudo apt-get install -y -qq valgrind",
    },
    {
      name: "Cache iai-callgrind-runner",
      uses: ACTIONS.cache,
      with: {
        path: "~/.cargo/bin/iai-callgrind-runner",
        key: "iai-callgrind-runner-0.16.2-${{ runner.os }}-${{ runner.arch }}",
      },
    },
    {
      name: "Install iai-callgrind-runner if missing",
      run: sh`
        if ! command -v iai-callgrind-runner >/dev/null 2>&1; then
          cargo install --locked iai-callgrind-runner --version 0.16.2
        fi
      `,
    },
    {
      name: "Run Rust Callgrind benchmarks",
      run: sh`
        node floors/rust-callgrind/run.mjs --out-dir=results/ci
        cat floors/rust-callgrind/results/ci/rust-callgrind.md >> "$GITHUB_STEP_SUMMARY"
      `,
    },
    uploadArtifactStep("floors-rust-callgrind", "floors/rust-callgrind/results/ci"),
  ],
};
