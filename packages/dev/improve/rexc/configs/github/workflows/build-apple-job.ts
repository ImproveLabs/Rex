import { ACTIONS, sh, uploadArtifactStep } from "wac-fest";
import { workspaceSteps } from "#workspace-steps";

/** Builds the RexcMacros compiler plugin, which the npm package ships for SwiftPM (`apple/bin/RexcMacros`). */
export const buildAppleJob = {
  name: "Build RexcMacros (darwin)",
  "runs-on": "macos-26",
  "timeout-minutes": 30,
  steps: [
    ...workspaceSteps(),
    { name: "Set up Xcode", uses: ACTIONS.setupXcode, with: { "xcode-version": "latest-stable" } },
    {
      name: "Build RexcMacros",
      "working-directory": "rexc-apple",
      // SwiftPM links the macro, built as a dependency of RexcCore, as RexcMacros-tool.
      run: sh`
        swift build -c release --target RexcCore
        [ -x .build/release/RexcMacros ] || cp .build/release/RexcMacros-tool .build/release/RexcMacros
      `,
    },
    uploadArtifactStep("rexc-macros", "rexc-apple/.build/release/RexcMacros"),
  ],
};
