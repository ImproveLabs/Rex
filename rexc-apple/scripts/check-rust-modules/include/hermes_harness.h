#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RexcTestHermesSession RexcTestHermesSession;

typedef void (*RexcTestVoidFn)(void* _Nullable ctx);
typedef void (*RexcTestRtFn)(void* _Nullable ctx, void* _Nonnull runtimePointer);
typedef bool (*RexcTestGetModuleFn)(
    void* _Nullable ctx,
    void* _Nonnull runtimePointer,
    const char* _Nonnull name,
    void* _Nonnull outObjectPointer,
    char* _Nullable* _Nullable outError);
typedef size_t (*RexcTestGetNamesFn)(
    void* _Nullable ctx,
    const char* _Nonnull* _Nullable* _Nonnull outNames);
typedef void (*RexcTestFreeNamesFn)(const char* _Nonnull* _Nullable names, size_t count);

bool rexc_test_register(void);

RexcTestHermesSession* _Nonnull rexc_hermes_start(
    void* _Nullable callbackContext,
    RexcTestGetModuleFn _Nonnull getModule,
    RexcTestGetNamesFn _Nonnull getNames,
    RexcTestFreeNamesFn _Nonnull freeNames);

void rexc_hermes_run_sync(
    RexcTestHermesSession* _Nonnull session,
    RexcTestRtFn _Nonnull fn,
    void* _Nullable ctx);

void rexc_hermes_post_on_js_thread(
    void* _Nonnull sessionPointer,
    RexcTestVoidFn _Nonnull run,
    void* _Nullable taskContext,
    RexcTestVoidFn _Nonnull destroy);

void rexc_hermes_report_js_error(
    void* _Nonnull runtimePointer,
    const void* _Nonnull jsErrorPointer);

bool rexc_hermes_eval_hbc(
    RexcTestHermesSession* _Nonnull session,
    const char* _Nonnull hbcPath,
    char* _Nullable* _Nullable outError);

bool rexc_hermes_wait_flag(
    RexcTestHermesSession* _Nonnull session,
    const char* _Nonnull flagName,
    int timeoutMs);

bool rexc_hermes_get_bool_prop(
    RexcTestHermesSession* _Nonnull session,
    const char* _Nonnull propName);

size_t rexc_hermes_post_count(RexcTestHermesSession* _Nonnull session);
size_t rexc_hermes_reported_error_count(RexcTestHermesSession* _Nonnull session);
const char* _Nullable rexc_hermes_last_reported_error(RexcTestHermesSession* _Nonnull session);

void rexc_hermes_stop(
    RexcTestHermesSession* _Nonnull session,
    RexcTestVoidFn _Nullable beforeDestroy,
    void* _Nullable beforeCtx);

void rexc_hermes_free_string(char* _Nullable str);

#ifdef __cplusplus
}
#endif
