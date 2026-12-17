/*
 * The Rex C ABI on Android: how Rust calls the same Kotlin module instances JavaScript calls.
 *
 * It lives in librex-core, which links kolibri and nothing with JavaScript in it (no JSI, Hermes or
 * React Native). Rust receives the table from rex_android_api() - in practice its address, handed
 * through JNI by `RexHost.apiPointer` - so the Rust library has no link-time dependency on this one.
 *
 * Calling convention (mirrors what Expo's compiler plugin generates for JavaScript):
 *  - Bind a module by name, then a member by name and `signature`: "shape#fingerprint" (see RexMember
 *    in Kotlin). A differing shape or fingerprint fails the bind with ERR_REX_DRIFT naming the member,
 *    so stale generated code fails once, at startup, never as a JNI crash or a misread buffer.
 *  - Arguments: scalars and slot objects go in `slots`, in declared order, skipping buffered
 *    arguments; if any argument is buffered, the payload length follows as one int slot. Buffered
 *    arguments are written, in declared order, into this thread's buffer (rex_api.buffer) in Expo's
 *    typed binary format before the call.
 *  - A buffered result is returned as `len` bytes at `data` (this thread's buffer); copy it before the
 *    next call on this thread. A String result is returned as UTF-8 at `data` (thread scratch).
 *  - Every function may be called from any thread. Nothing here touches a JavaScript thread.
 */
#ifndef REX_ANDROID_H
#define REX_ANDROID_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Versioning rule for rex_api.
 * - REX_ANDROID_ABI_VERSION is the major version. Bump it for any incompatible change: removing, reordering
 *   or retyping an entry, or changing what an entry does. A Rust crate built for another version refuses the
 *   table with ERR_REX_ABI.
 * - Compatible changes only append entries at the end. The version stays and `size` (sizeof(rex_api) in the
 *   core) grows. A crate built against a longer table refuses a core whose `size` is smaller (it would call
 *   past the end); a crate built against a shorter table reads its prefix and works with a newer core.
 * - Every entry's index is pinned at compile time on both sides (static_assert in RexCore.cpp, offset_of! in
 *   rust/rex/src/android/sys.rs), so an edit that moves an entry fails to build on the side that made it.
 * - The Kotlin classes (dev.improve.rex.*) and librex-core can come from different builds: a consumer's
 *   expo-modules-core compiles librex-core from the AAR's cpp zip. JNI_OnLoad compares RexAbi.VERSION with
 *   this version and refuses to load on a mismatch, naming both.
 */
#define REX_ANDROID_ABI_VERSION 5

typedef union rex_jvalue {
  uint8_t z;
  int8_t b;
  uint16_t c;
  int16_t s;
  int32_t i;
  int64_t j;
  float f;
  double d;
  void* l;
} rex_jvalue;

typedef struct rex_module rex_module;
typedef struct rex_function rex_function;

/** An error: Kotlin's `JavaScriptThrowable.code` (or the exception class name) and its message. */
typedef struct rex_error {
  char* code;
  char* message;
  uint8_t* fields;
  size_t fields_len;
} rex_error;

typedef struct rex_result {
  rex_jvalue value;
  const uint8_t* data;
  int64_t len;
  int32_t is_null;
} rex_result;

/** An async call settled: ok=1 with the result bytes, or ok=0 with code and message. Called once. */
typedef void (*rex_complete_fn)(void* ctx, int32_t ok, const uint8_t* data, size_t len, const char* code, const char* message);
/** One emit: the payload, encoded as a buffered value of the event's type. Valid during the call. */
typedef void (*rex_event_fn)(void* ctx, const uint8_t* data, size_t len);
/** Releases a context the core no longer calls. */
typedef void (*rex_drop_fn)(void* ctx);

/**
 * Calls a Rust closure handed to a function-typed parameter. Its arguments are the first `len` bytes
 * of this thread's binary buffer (the lambda's parameters, encoded in order). Writes the result to
 * this thread's buffer and returns its length, or returns -1 with *error set (see error_new).
 * Runs inline on the thread that invoked the Kotlin lambda.
 */
typedef int64_t (*rex_closure_fn)(void* ctx, const uint8_t* args, size_t len, rex_error** error);

/**
 * Calls a Rust closure whose parameters and result are all JVM primitives, with no buffer and nothing boxed: the
 * path of a Kotlin `fun interface` parameter whose method takes and returns only `Int`, `Long`, `Float`, `Double` and
 * `Boolean` (or returns `Unit`). Argument i is slots[i]: an `Int`, `Long` or `Boolean` as its value, a `Float` or a
 * `Double` as its IEEE bits, zero-extended; the result goes to *out the same way (0 for `Unit`). Returns 0, or -1 with
 * *error set (see error_new). Runs inline on the thread that invoked the Kotlin lambda.
 */
typedef int32_t (*rex_closure_slots_fn)(void* ctx, const int64_t* slots, int64_t* out, rex_error** error);

/**
 * Starts an async Rust closure, for a `suspend (A) -> R` or `(A) -> Promise<R>` parameter. Arguments as for
 * rex_closure_fn; `call` names this call. Returns the result's length on this thread's buffer when the future
 * was ready at its first poll, -1 with *error set, or REX_PENDING: then the closure settles `call` exactly
 * once later with closure_settle, from any thread, unless cancel(ctx, call) came first.
 */
typedef int64_t (*rex_async_closure_fn)(void* ctx, const uint8_t* args, size_t len, int64_t call, rex_error** error);
/** The Kotlin coroutine waiting on `call` was cancelled: drop its future and do not settle it. */
typedef void (*rex_cancel_fn)(void* ctx, int64_t call);
#define REX_PENDING (-2)

/** Rex buffers, declared in rex_buffers.h. */
struct rex_buffer_api;

/**
 * A primitive-array argument: pass a pointer to one in the slot as `l`; the core copies it into a JVM array
 * for the call. Shape codes: `B` byte[] (len in bytes), and with len counting elements `N` int[] (int32),
 * `G` long[] (int64), `R` float[], `U` double[], `O` boolean[] (one byte, 0 or 1): the primitive arrays Expo supports.
 */
typedef struct rex_bytes {
  const uint8_t* data;
  int64_t len;
} rex_bytes;

/** A Rust closure as the core holds it. Pass it in a function slot (`f`) as `l`. */
typedef struct rex_closure rex_closure;

typedef struct rex_api {
  uint32_t abi_version;
  uint32_t size;

  rex_module* (*module_bind)(void* host, const char* name, rex_error** error);
  void (*module_release)(rex_module* module);

  const rex_function* (*function_bind)(rex_module* module, const char* name, const char* signature, rex_error** error);
  const rex_function* (*getter_bind)(rex_module* module, const char* name, const char* signature, rex_error** error);
  const rex_function* (*setter_bind)(rex_module* module, const char* name, const char* signature, rex_error** error);

  /** This thread's binary buffer and its capacity. */
  uint8_t* (*buffer)(size_t* capacity);

  /** A synchronous call. Returns 0, or -1 with *error set. */
  int32_t (*call)(const rex_function* function, const rex_jvalue* slots, rex_result* out, rex_error** error);

  /**
   * Starts an async call. Returns its id, or 0 with *error set (then neither callback runs). Exactly
   * one of complete(ctx, ...) or drop(ctx) runs afterwards: complete when it settles, drop when it was
   * cancelled first. complete may run before this returns, and on any thread.
   */
  int64_t (*call_async)(const rex_function* function, const rex_jvalue* slots, rex_complete_fn complete, rex_drop_fn drop, void* ctx, rex_error** error);
  /** Cancels an async call: its coroutine is cancelled and drop(ctx) runs instead of complete. */
  void (*cancel)(int64_t id);

  /** Subscribes to an @Event. Returns a subscription id, or 0 with *error set. */
  int64_t (*subscribe)(rex_module* module, const char* event, const char* signature, rex_event_fn on_event, rex_drop_fn drop, void* ctx, rex_error** error);
  /** Ends a subscription. No call to on_event starts after this returns; drop(ctx) runs once no call is in flight. */
  void (*unsubscribe)(rex_module* module, int64_t id);

  void (*string_free)(char* string);
  void (*error_free)(rex_error* error);

  /** Whether a shared library whose file name contains `name` is mapped into this process. */
  int32_t (*is_library_loaded)(const char* name);

  /**
   * Wraps a Rust closure. Kotlin may call it from any thread, inline, until it is released and every
   * lambda holding it is gone; then drop(ctx) runs once, on whichever thread let go last.
   */
  rex_closure* (*closure_new)(void* ctx, rex_closure_fn call, rex_drop_fn drop);
  /**
   * Rust lets go of the closure. With revoke=1, a Kotlin lambda that still holds it throws
   * ERR_REX_CLOSURE_DROPPED from then on (a call already running finishes). With revoke=0 it stays
   * callable until Kotlin drops the last lambda.
   */
  void (*closure_release)(rex_closure* closure, int32_t revoke);
  /** An error for a rex_closure_fn to return; the core frees it. */
  rex_error* (*error_new)(const char* code, const char* message);

  /**
   * Buffered arguments over the buffer's capacity (256 KiB): hands `data` (the arguments encoded in
   * order, as they would have been on the buffer) to Expo's overflow route for the next call of
   * `function` on this thread. Pass -1 as the payload length in that call. Returns 0, or -1 with *error set.
   */
  int32_t (*overflow_arguments)(const rex_function* function, const uint8_t* data, int64_t len, rex_error** error);

  /* --- Appended entries: the ABI version stays, `size` grows (see the versioning rule above). --- */

  /**
   * This thread's JNIEnv, attaching the thread if needed. Ask again for every call: another library in the
   * process (JNA, jni-rs) may detach the thread between two calls, which leaves a kept env dead.
   */
  void* (*current_env)(void);
  /** [call] with the caller's JNIEnv for this thread (from current_env). */
  int32_t (*call_on)(void* env, const rex_function* function, const rex_jvalue* slots, rex_result* out, rex_error** error);

  /**
   * Wraps an async Rust closure (see rex_async_closure_fn). Its lifetime is a closure_new closure's, released
   * with closure_release; a call still pending when it is released or revoked runs on and settles.
   */
  rex_closure* (*async_closure_new)(void* ctx, rex_async_closure_fn start, rex_cancel_fn cancel, rex_drop_fn drop);
  /** Settles a pending async closure call: ok=1 with the result encoded in data (any size), or ok=0 with code and message. */
  void (*closure_settle)(int64_t call, int32_t ok, const uint8_t* data, size_t len, const char* code, const char* message);

  /** Rex buffers (rex_buffers.h): memory Kotlin and Rust share without copying. Shape code `X` passes one. */
  const struct rex_buffer_api* (*buffers)(void);

  /**
   * The process's current host: the RexHost started last and not yet closed, or NULL. Rust code that never got the
   * host's pointers from Kotlin finds the table with rex_android_api() (an exported symbol of librex-core) and the
   * host here, so no `external fun` of the app has to hand them over.
   */
  void* (*current_host)(void);

  /**
   * Android activities as Rex tracks them (dev.improve.rex.RexActivities): `fn(ctx, id, 1)` when one is created and
   * `fn(ctx, id, 0)` when it is destroyed, on the thread the lifecycle callback runs on (the main thread). The
   * activities alive at subscription are reported created first, before this returns. Returns a token for
   * activity_unsubscribe, which calls `drop(ctx)` once no call is running.
   */
  int64_t (*activity_subscribe)(void* ctx, void (*fn)(void* ctx, int32_t id, int32_t created), rex_drop_fn drop);
  void (*activity_unsubscribe)(int64_t token);

  /**
   * Platform objects (`SharedRef<T>`, shape code `P`; DESIGN.md, "Platform objects"). ref_new returns a new JNI global
   * reference to `object`, a local or global reference valid on the calling thread (null for null); with
   * `delete_local` it then deletes `object`, a local reference. ref_delete deletes a global reference from ref_new or
   * from a call's result, on any thread. A `P` argument slot carries a global (or local) reference to the object
   * itself, which the core wraps in a `RexSharedRef` for the call; a `P` result carries a new global reference to the
   * object the returned `SharedRef` carries, which the caller owns (`value.l`; `is_null` for null).
   */
  void* (*ref_new)(void* object, int32_t delete_local);
  void (*ref_delete)(void* global);

  /**
   * closure_new with the closure's primitive path as well (rex_closure_slots_fn): what Kotlin calls for a lambda of a
   * primitive `fun interface`. Every sync closure Rust makes comes from here; `slots` fails for one whose types are
   * not all primitives, which Kotlin never calls so.
   */
  rex_closure* (*closure_new_slots)(void* ctx, rex_closure_fn call, rex_closure_slots_fn slots, rex_drop_fn drop);
} rex_api;

const rex_api* rex_android_api(void);

#ifdef __cplusplus
}
#endif

#endif
