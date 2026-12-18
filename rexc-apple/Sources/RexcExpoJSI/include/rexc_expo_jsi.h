#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RexcExpoJsBridge RexcExpoJsBridge;

typedef void (*RexcExpoJsTaskFn)(void* _Nullable context);
typedef void (*RexcExpoJsPostFn)(
    void* _Nullable hostContext,
    RexcExpoJsTaskFn _Nonnull run,
    void* _Nullable taskContext,
    RexcExpoJsTaskFn _Nonnull destroy);
typedef void (*RexcExpoJsReportFn)(
    void* _Nullable hostContext,
    void* _Nonnull runtimePointer,
    const void* _Nonnull jsErrorPointer);
typedef void (*RexcExpoJsReleaseHostFn)(void* _Nullable hostContext);

typedef struct RexcExpoJsHost {
  void* _Nullable context;
  RexcExpoJsPostFn _Nullable post;
  RexcExpoJsReportFn _Nullable report;
  RexcExpoJsReleaseHostFn _Nullable release;
} RexcExpoJsHost;

/// Allocates a per-runtime Rust module bridge.
RexcExpoJsBridge* _Nonnull rexc_expo_js_create(void);

/// Attaches the runtime and host callbacks before the first lookup.
bool rexc_expo_js_attach(
    RexcExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    RexcExpoJsHost host,
    char* _Nullable* _Nullable outError);

/// Scalar-argument variant of `rexc_expo_js_attach` for callers without a C module import.
bool rexc_expo_js_attach_callbacks(
    RexcExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    void* _Nullable context,
    RexcExpoJsPostFn _Nullable post,
    RexcExpoJsReportFn _Nullable report,
    RexcExpoJsReleaseHostFn _Nullable release,
    char* _Nullable* _Nullable outError);

/// Looks up and caches a Rust module object, writing it into `outObjectPointer` (`jsi::Object *`).
/// Returns `true` when found, `false` with `*outError == NULL` when missing, or `false` with `*outError != NULL` on error.
bool rexc_expo_js_get(
    RexcExpoJsBridge* _Nonnull bridge,
    void* _Nonnull runtimePointer,
    const char* _Nonnull name,
    void* _Nonnull outObjectPointer,
    char* _Nullable* _Nullable outError);

/// Returns whether Rust registered a module with `name`.
bool rexc_expo_js_has_module(const char* _Nonnull name);

/// Returns all registered Rust module names. Free the result with `rexc_expo_js_free_module_names`.
size_t rexc_expo_js_module_names(const char* _Nonnull* _Nullable* _Nonnull outNames);

/// Frees an array returned by `rexc_expo_js_module_names`.
void rexc_expo_js_free_module_names(const char* _Nonnull* _Nullable names, size_t count);

/// Closes cached module objects and runtime state before the JSI runtime is invalidated.
void rexc_expo_js_close(RexcExpoJsBridge* _Nonnull bridge);

/// Frees the bridge after it has been closed.
void rexc_expo_js_destroy(RexcExpoJsBridge* _Nonnull bridge);

/// Frees a C string returned via `outError`.
void rexc_expo_js_free_string(char* _Nullable str);

#ifdef __cplusplus
}
#endif
