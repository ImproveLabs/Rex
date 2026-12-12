#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
api="$root/android/api"
cpp="$api/src/main/cpp"
out="$PWD/target/${1:-desktop}"
mkdir -p "$out"
version=260318099.0.9
cache="${GRADLE_USER_HOME:-$HOME/.gradle}/caches/modules-2/files-2.1"
hermes=( "$cache"/com.facebook.hermes/hermes-android/"$version"/*/*-release.aar )
unzip -qo "${HERMES_AAR:-${hermes[0]}}" 'prefab/modules/hermesvm/include/*' -d "$out"
flags=(-std=c++20 -O3 -DNDEBUG -I"$cpp" -I"$out/prefab/modules/hermesvm/include")
case "${1:-desktop}" in
  desktop)
    if [[ ! -d "$api/build/hermes-env-jsi" || ! -d "$api/build/hermes-env-libs" ]]; then
      (cd "$root/android" && ./gradlew --max-workers=4 :api:unpackHermesEnvJsi :api:unpackHermesEnvLibs)
    fi
    cargo build --release -j4 --locked
    libs="$api/build/hermes-env-libs"
    clang++ "${flags[@]}" -I"$api/build/hermes-env-jsi" Runner.cpp "$cpp"/rex-jsi/*.cpp \
      target/release/librex_js_tests.a -L"$libs" -lhermes-test-env -Wl,-rpath,"$libs" -o "$out/rex"
    ;;
  android)
    react=( "$cache"/com.facebook.react/react-android/0.89.0/*/*-release.aar )
    unzip -qo "${REACT_AAR:-${react[0]}}" 'prefab/modules/jsi/include/*' -d "$out"
    unzip -qjo "${REACT_AAR:-${react[0]}}" 'jni/arm64-v8a/libjsi.so' 'jni/arm64-v8a/libc++_shared.so' -d "$out"
    unzip -qjo "${HERMES_AAR:-${hermes[0]}}" 'jni/arm64-v8a/libhermesvm.so' -d "$out"
    ndk=${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/28.2.13676358}
    bin="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin"
    cargo build --release -j4 --locked --target aarch64-linux-android
    "$bin/aarch64-linux-android26-clang++" "${flags[@]}" -I"$out/prefab/modules/jsi/include" \
      Runner.cpp "$cpp"/rex-jsi/*.cpp target/aarch64-linux-android/release/librex_js_tests.a \
      -Wl,--export-dynamic -L"$out" -lhermesvm -ljsi -ldl -llog -o "$out/rex"
    "$bin/llvm-strip" "$out/rex"
    ;;
  *) echo 'expected desktop or android' >&2; exit 2 ;;
esac

hermesc=${HERMESC:-$PWD/target/package/hermesc/osx-bin/hermesc}
if [[ ! -x "$hermesc" ]]; then
  (cd target && tar -xzf "$(npm pack --silent "hermes-compiler@$version")" package/hermesc/osx-bin/hermesc)
fi
for source in *.js; do
  "$hermesc" -O -emit-binary -out "$out/${source%.js}.hbc" "$source"
done
if [[ ${1:-desktop} == desktop ]]; then
  "$out/rex" "$out/test.hbc" --reload
fi
