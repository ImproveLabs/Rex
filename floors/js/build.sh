#!/usr/bin/env bash
# Builds every native & wasm piece of the JS floors into build/. Release flags throughout.
# Works on both macOS (Darwin) and Linux (Ubuntu).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

OS="$(uname -s)"
node_include="$(dirname "$(node -p process.execPath)")/../include/node"
cflags=(-O3 -DNDEBUG -fPIC -Wall -Wno-unused-parameter -I"$node_include")
if [[ "$OS" == "Darwin" ]]; then
  addon=(-shared -undefined dynamic_lookup)
  ffi_lib="build/libfloor_ffi.dylib"
  ffi_libs=()
else
  addon=(-shared)
  ffi_lib="build/libfloor_ffi.so"
  ffi_libs=(-lpthread)
fi

CC="${CC:-clang}"
CXX="${CXX:-clang++}"

"$CC" "${cflags[@]}" -std=gnu11 -D_GNU_SOURCE -DNAPI_VERSION=10 "${addon[@]}" napi/floor.c -o build/floor.node "${ffi_libs[@]}"
"$CC" "${cflags[@]}" -std=gnu11 -D_GNU_SOURCE -DNAPI_EXPERIMENTAL "${addon[@]}" napi/floor.c -o build/floor_exp.node "${ffi_libs[@]}"
"$CC" "${cflags[@]}" -std=gnu11 -D_GNU_SOURCE "${addon[@]}" napi/tiny.c -o build/tiny.node
if "$CXX" "${cflags[@]}" -std=c++20 -Iv8fast "${addon[@]}" v8fast/fast.cc -o build/v8fast.node; then
  echo "built build/v8fast.node"
else
  echo "warning: build/v8fast.node failed to compile against current Node V8 headers; skipping v8fast" >&2
  rm -f build/v8fast.node
fi
"$CC" -O3 -DNDEBUG -fPIC -shared ffi/floor_ffi.c -o "$ffi_lib" "${ffi_libs[@]}"

# wasm: freestanding C, no libc, linked with wasm-ld.
"$CC" --target=wasm32 -O3 -nostdlib -fno-builtin -Wl,--no-entry -Wl,--export-dynamic -Wl,--import-undefined \
  -Wl,--initial-memory=16777216 wasm/floor.c -o build/floor.wasm
wat2wasm wasm/jsstring.wat -o build/jsstring.wasm
wat2wasm wasm/tiny.wat -o build/tiny.wasm

if [[ "${SKIP_HERMES:-0}" != "1" ]]; then
  ./hermes/build.sh
fi
