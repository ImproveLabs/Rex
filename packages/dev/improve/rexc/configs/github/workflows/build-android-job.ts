import { ACTIONS, setupJavaStep, sh, uploadArtifactStep } from "wac-fest";
import { workspaceSteps } from "#workspace-steps";

/**
 * Publishes the Android libraries and Gradle plugins to a Maven repository the npm package carries
 * (`android/maven`): `:react` and `:gradle-plugin` once, and `:compiler-plugin` once per Kotlin version it supports.
 */
export const buildAndroidJob = {
  name: "Build Android Maven repository",
  "runs-on": "macos-15",
  "timeout-minutes": 45,
  steps: [
    ...workspaceSteps(),
    setupJavaStep("17"),
    {
      name: "Setup Android SDK & NDK",
      uses: ACTIONS.setupAndroid,
      with: { packages: "platform-tools" },
    },
    {
      name: "Install NDK 27.1.12297006",
      run: `sdkmanager "platforms;android-36" "ndk;27.1.12297006" "cmake;3.22.1"`,
    },
    {
      name: "Publish :react, :gradle-plugin, and :compiler-plugin per Kotlin version",
      run: sh`
        MAVEN_OUT="$GITHUB_WORKSPACE/maven"
        ./gradlew -PskipHermesEnvBuild -PrexcMavenRepo="$MAVEN_OUT" \
          :gradle-plugin:publishAllPublicationsToRexcLocalRepository \
          :react:publishAllPublicationsToRexcLocalRepository
        while IFS= read -r kv; do
          [ -z "$kv" ] && continue
          ./gradlew -PkotlinVersion="$kv" -PskipHermesEnvBuild -PrexcMavenRepo="$MAVEN_OUT" \
            :compiler-plugin:publishAllPublicationsToRexcLocalRepository
        done < repos.gen/expo-modules-v2-android/gradle/kotlin-versions.txt
      `,
    },
    uploadArtifactStep("android-maven", "maven"),
  ],
};
