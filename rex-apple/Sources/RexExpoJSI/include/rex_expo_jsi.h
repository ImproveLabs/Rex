#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RexExpoJsBridge RexExpoJsBridge;

typedef void (*RexExpoJsTaskFn)(void* _Nullable context);
typedef void (*RexExpoJsPostFn)(
    void* _Nullable hostContext,
    RexExpoJsTaskFn _Nonnull run,
    void* _Nullable taskContext,
    RexExpoJsTaskFn _Nonnull destroy);
typedef void (*RexExpoJsReportFn)(
    void* _Nullable hostContext,
    void* _Nonnull runtimePointer,
    const void* _Nonnull jsErrorPointer);
typedef void (*RexExpoJsReleaseHostFn)(void* _Nullable hostContext);

typedef struct RexExpoJsHost {
  void* _Nullable context;
  RexExpoJsPostFn _Nullable post;
  RexExpoJsReportFn _Nullable report;
  RexExpoJsReleaseHostFn _Nullable release;
} RexExpoJsHost;

/// Allocates a per-runtime Rust module bridge.
RexExpoJsBridge* _Nonnull rex_expo_js_create(void);

/// Attaches the runtime and host callbacks before the first lookup.
bool rex_expo_js_attach(
    RexExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    RexExpoJsHost host,
    char* _Nullable* _Nullable outError);

/// Scalar-argument variant of `rex_expo_js_attach` for callers without a C module import.
bool rex_expo_js_attach_callbacks(
    RexExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    void* _Nullable context,
    RexExpoJsPostFn _Nullable post,
    RexExpoJsReportFn _Nullable report,
    RexExpoJsReleaseHostFn _Nullable release,
    char* _Nullable* _Nullable outError);

/// Looks up and caches a Rust module object, writing it into `outObjectPointer` (`jsi::Object *`).
/// Returns `true` when found, `false` with `*outError == NULL` when missing, or `false` with `*outError != NULL` on error.
bool rex_expo_js_get(
    RexExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    const char* _Nonnull name,
    void* _Nonnull outObjectPointer,
    char* _Nullable* _Nullable outError);

/// Returns whether Rust registered a module with `name`.
bool rex_expo_js_has_module(const char* _Nonnull name);

/// Returns all registered Rust module names. Free the result with `rex_expo_js_free_module_names`.
size_t rex_expo_js_module_names(const char* _Nonnull* _Nullable* _Nonnull outNames);

/// Frees an array returned by `rex_expo_js_module_names`.
void rex_expo_js_free_module_names(const char* _Nonnull* _Nullable names, size_t count);

/// Closes cached module objects and runtime state before the JSI runtime is invalidated.
void rex_expo_js_close(RexExpoJsBridge* _Nonnull bridge);

/// Frees the bridge after it has been closed.
void rex_expo_js_destroy(RexExpoJsBridge* _Nonnull bridge);

/// Frees a C string returned via `outError`.
void rex_expo_js_free_string(char* _Nullable str);

#ifdef __cplusplus
}
#endif
