import { ACTIONS, sh, uploadArtifactStep } from "wac-fest";
import { workspaceSteps } from "#workspace-steps";

/** Builds the RexMacros compiler plugin, which the npm package ships for SwiftPM (`apple/bin/RexMacros`). */
export const buildAppleJob = {
  name: "Build RexMacros (darwin)",
  "runs-on": "macos-26",
  "timeout-minutes": 30,
  steps: [
    ...workspaceSteps(),
    { name: "Set up Xcode", uses: ACTIONS.setupXcode, with: { "xcode-version": "latest-stable" } },
    {
      name: "Build RexMacros",
      "working-directory": "rex-apple",
      // SwiftPM links the macro, built as a dependency of RexCore, as RexMacros-tool.
      run: sh`
        swift build -c release --target RexCore
        [ -x .build/release/RexMacros ] || cp .build/release/RexMacros-tool .build/release/RexMacros
      `,
    },
    uploadArtifactStep("rex-macros", "rex-apple/.build/release/RexMacros"),
  ],
};
