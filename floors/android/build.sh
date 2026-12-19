#!/bin/bash
# Builds the floors benchmark without Gradle or Cargo:
#   out/host/  classes + libfloors.dylib for HotSpot (JDK 17)
#   out/art/   floors.zip (dex) + libfloors.so (arm64, API 34) for ART via app_process
# Kotlin comes from the compiler jars in ~/.gradle/caches (no kotlinc install needed).
set -euo pipefail
cd "$(dirname "$0")"
HERE=$PWD
G=~/.gradle/caches/modules-2/files-2.1
SDK=~/Library/Android/sdk
NDK=$SDK/ndk/28.2.13676358
BT=$SDK/build-tools/36.0.0
JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}
j() { ls $G/$1 | head -1; }
STDLIB=$(ls $G/org.jetbrains.kotlin/kotlin-stdlib/2.2.21/*/kotlin-stdlib-2.2.21.jar)
COROUTINES=$(ls $G/org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.8.1/*/kotlinx-coroutines-core-jvm-1.8.1.jar)
KCP=$(ls $G/org.jetbrains.kotlin/kotlin-compiler-embeddable/2.2.21/*/*.jar $STDLIB \
  $G/org.jetbrains.kotlin/kotlin-script-runtime/2.2.21/*/*.jar $G/org.jetbrains.kotlin/kotlin-reflect/2.2.21/*/*.jar \
  $G/org.jetbrains.kotlin/kotlin-daemon-embeddable/2.2.21/*/*.jar $G/org.jetbrains.intellij.deps/trove4j/1.0.20200330/*/*.jar \
  $COROUTINES $G/org.jetbrains/annotations/13.0/*/*.jar | tr '\n' ':')

rm -rf out && mkdir -p out/stubs out/classes out/host out/art
kotlinc() { "$JAVA_HOME/bin/java" -cp "$KCP" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 11 "$@"; }

echo "== compile"
kotlinc -cp "$STDLIB" -d out/stubs stubs/Annotations.kt
"$JAVA_HOME/bin/javac" --release 11 -nowarn -d out/classes java/floors/Mem.java 2>&1 | grep -v "proprietary API\|warning" || true
kotlinc -cp "$STDLIB:$COROUTINES:out/stubs:out/classes" -d out/classes kotlin/*.kt

echo "== host dylib"
clang -O2 -shared -fPIC -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/darwin" -o out/host/libfloors.dylib native/floors.c

echo "== dex"
"$BT/d8" --release --min-api 34 --lib $SDK/platforms/android-36/android.jar --output out/art/floors.zip \
  $(find out/classes -name '*.class') "$STDLIB" "$COROUTINES" 2>&1 | grep -v "^Warning\|missing class\|^  " || true

echo "== android so"
$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android34-clang -O2 -shared -fPIC \
  -o out/art/libfloors.so native/floors.c
ls -la out/host out/art
