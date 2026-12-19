#!/bin/bash
# HotSpot JDK 17 run. Usage: ./run-host.sh [group ...]   (groups: 1 2 3a 3b 4 5 6 7 8 9 10; none = all)
# Extra JVM flags via JOPTS, e.g. JOPTS=-Dfloors.quick=1 for a short smoke run.
set -euo pipefail
cd "$(dirname "$0")"
G=~/.gradle/caches/modules-2/files-2.1
JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}
CP=out/classes:$(ls $G/org.jetbrains.kotlin/kotlin-stdlib/2.2.21/*/kotlin-stdlib-2.2.21.jar):$(ls $G/org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.8.1/*/kotlinx-coroutines-core-jvm-1.8.1.jar)
echo "# host: $(sysctl -n machdep.cpu.brand_string) uptime before: $(uptime)"
"$JAVA_HOME/bin/java" ${JOPTS:-} -Dfloors.lib="$PWD/out/host/libfloors.dylib" -cp "$CP" floors.MainKt "$@"
echo "# uptime after: $(uptime)"
