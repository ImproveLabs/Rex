#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RexTestHermesSession RexTestHermesSession;

typedef void (*RexTestVoidFn)(void* _Nullable ctx);
typedef void (*RexTestRtFn)(void* _Nullable ctx, void* _Nonnull runtimePointer);
typedef bool (*RexTestGetModuleFn)(
    void* _Nullable ctx,
    void* _Nonnull runtimePointer,
    const char* _Nonnull name,
    void* _Nonnull outObjectPointer,
    char* _Nullable* _Nullable outError);
typedef size_t (*RexTestGetNamesFn)(
    void* _Nullable ctx,
    const char* _Nonnull* _Nullable* _Nonnull outNames);
typedef void (*RexTestFreeNamesFn)(const char* _Nonnull* _Nullable names, size_t count);

bool rex_test_register(void);

RexTestHermesSession* _Nonnull rex_hermes_start(
    void* _Nullable callbackContext,
    RexTestGetModuleFn _Nonnull getModule,
    RexTestGetNamesFn _Nonnull getNames,
    RexTestFreeNamesFn _Nonnull freeNames);

void rex_hermes_run_sync(
    RexTestHermesSession* _Nonnull session,
    RexTestRtFn _Nonnull fn,
    void* _Nullable ctx);

void rex_hermes_post_on_js_thread(
    void* _Nonnull sessionPointer,
    RexTestVoidFn _Nonnull run,
    void* _Nullable taskContext,
    RexTestVoidFn _Nonnull destroy);

void rex_hermes_report_js_error(
    void* _Nonnull runtimePointer,
    const void* _Nonnull jsErrorPointer);

bool rex_hermes_eval_hbc(
    RexTestHermesSession* _Nonnull session,
    const char* _Nonnull hbcPath,
    char* _Nullable* _Nullable outError);

bool rex_hermes_wait_flag(
    RexTestHermesSession* _Nonnull session,
    const char* _Nonnull flagName,
    int timeoutMs);

bool rex_hermes_get_bool_prop(
    RexTestHermesSession* _Nonnull session,
    const char* _Nonnull propName);

size_t rex_hermes_post_count(RexTestHermesSession* _Nonnull session);
size_t rex_hermes_reported_error_count(RexTestHermesSession* _Nonnull session);
const char* _Nullable rex_hermes_last_reported_error(RexTestHermesSession* _Nonnull session);

void rex_hermes_stop(
    RexTestHermesSession* _Nonnull session,
    RexTestVoidFn _Nullable beforeDestroy,
    void* _Nullable beforeCtx);

void rex_hermes_free_string(char* _Nullable str);

#ifdef __cplusplus
}
#endif
