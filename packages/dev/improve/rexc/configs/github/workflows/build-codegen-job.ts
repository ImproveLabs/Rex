import { checkoutStep, sh, uploadArtifactStep } from "wac-fest";

const targets = [
  { id: "darwin-arm64", runner: "macos-15", target: "aarch64-apple-darwin", exe: "rexc-codegen" },
  { id: "darwin-x64", runner: "macos-15", target: "x86_64-apple-darwin", exe: "rexc-codegen" },
  {
    id: "linux-x64",
    runner: "ubuntu-24.04",
    target: "x86_64-unknown-linux-gnu",
    exe: "rexc-codegen",
  },
  {
    id: "linux-arm64",
    runner: "ubuntu-24.04-arm",
    target: "aarch64-unknown-linux-gnu",
    exe: "rexc-codegen",
  },
  {
    id: "win32-x64",
    runner: "windows-latest",
    target: "x86_64-pc-windows-msvc",
    exe: "rexc-codegen.exe",
  },
];

/** Builds `rexc-codegen` for each platform package (`rexc-<id>`), each as the artifact `codegen-<id>`. */
export const buildCodegenJob = {
  name: "Build rexc-codegen (${{ matrix.id }})",
  "runs-on": "${{ matrix.runner }}",
  "timeout-minutes": 30,
  strategy: { "fail-fast": false, matrix: { include: targets } },
  steps: [
    checkoutStep(),
    {
      name: "Set up Rust",
      uses: "dtolnay/rust-toolchain@stable",
      with: { targets: "${{ matrix.target }}" },
    },
    {
      name: "Build rexc-codegen",
      "working-directory": "crates",
      run: "cargo build --release --target ${{ matrix.target }} -p rexc-codegen --bin rexc-codegen",
    },
    {
      name: "Stage binary",
      shell: "bash",
      run: sh`
        mkdir -p staged/\${{ matrix.id }}
        cp crates/target/\${{ matrix.target }}/release/\${{ matrix.exe }} staged/\${{ matrix.id }}/\${{ matrix.exe }}
      `,
    },
    uploadArtifactStep("codegen-${{ matrix.id }}", "staged/${{ matrix.id }}/${{ matrix.exe }}"),
  ],
};
