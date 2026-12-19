#!/usr/bin/env bash
# Desktop Hermes floors (macOS).
# Prefers official Maven Central `com.facebook.hermes:hermes-ios:<version>` (ships macOS
# hermesvm.framework, JSI/Hermes headers, and hermesc) so CI and clean checkouts work without
# mavenLocal or Gradle caches. Falls back to mavenLocal hermes-test-environment if requested.
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "hermes floors: desktop prebuilt hermesvm.framework is macOS-only; skipping on $(uname -s)" >&2
  exit 0
fi

version="260318099.0.9"
mkdir -p target

env_dir="$HOME/.m2/repository/io/github/expo/hermes-test-environment/0.1.0-SNAPSHOT"
cache="${GRADLE_USER_HOME:-$HOME/.gradle}/caches/modules-2/files-2.1"
aar=( "$cache"/com.facebook.hermes/hermes-android/"$version"/*/*-release.aar )

if [[ "${HERMES_FORCE_MAVEN_CENTRAL:-0}" != "1" && -f "$env_dir/hermes-test-environment-0.1.0-SNAPSHOT-native-libs.zip" && -f "${aar[0]:-}" ]]; then
  unzip -qo "$env_dir/hermes-test-environment-0.1.0-SNAPSHOT-native-libs.zip" -d target/libs
  unzip -qo "$env_dir/hermes-test-environment-0.1.0-SNAPSHOT-jsi-cpp.zip" -d target/jsi
  unzip -qo "${aar[0]}" 'prefab/modules/hermesvm/include/*' -d target
  hermesc="target/package/hermesc/osx-bin/hermesc"
  if [[ ! -x "$hermesc" ]]; then
    (cd target && tar -xzf "$(npm pack --silent "hermes-compiler@$version")" package/hermesc/osx-bin/hermesc)
  fi
  clang++ -std=c++20 -O3 -DNDEBUG -Itarget/jsi -Itarget/prefab/modules/hermesvm/include runner.cpp \
    -Ltarget/libs -lhermes-test-env -Wl,-rpath,"$PWD/target/libs" -o target/floors
else
  tarball="target/hermes-ios-${version}-release.tar.gz"
  fw_dir="target/maven-hermes/destroot/Library/Frameworks/macosx"
  if [[ ! -d "$fw_dir/hermesvm.framework" ]]; then
    url="https://repo1.maven.org/maven2/com/facebook/hermes/hermes-ios/${version}/hermes-ios-${version}-hermes-ios-release.tar.gz"
    echo "hermes floors: fetching ${url}..." >&2
    curl -fsSL "$url" -o "$tarball"
    mkdir -p target/maven-hermes
    tar -xzf "$tarball" -C target/maven-hermes \
      ./destroot/include ./destroot/bin/hermesc ./destroot/Library/Frameworks/macosx
    rm -f "$tarball"
  fi
  hermesc="target/maven-hermes/destroot/bin/hermesc"
  # hermesvm.framework exports both Hermes and JSI symbols on macOS; link directly against it.
  clang++ -std=c++20 -O3 -DNDEBUG \
    -Itarget/maven-hermes/destroot/include \
    runner.cpp \
    -F"$PWD/$fw_dir" -framework hermesvm \
    -Wl,-rpath,"$PWD/$fw_dir" \
    -o target/floors
fi

"$hermesc" -O -emit-binary -out target/bench.hbc bench.js
printf 'globalThis.QUICK = 1;\n' | cat - bench.js > target/bench-quick.js
"$hermesc" -O -emit-binary -out target/bench-quick.hbc target/bench-quick.js
