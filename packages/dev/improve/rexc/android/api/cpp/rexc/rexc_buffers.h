/*
 * Rexc buffers on Android: memory Kotlin and Rust share without copying (DESIGN.md, "Buffers").
 *
 * A buffer is a Kotlin `dev.improve.rexc.RexcBuffer`, whose memory is a direct `ByteBuffer` from
 * `ByteBuffer.allocateDirect`: non-movable, at least 8-byte aligned, freed by ART's garbage collector
 * once nothing refers to it. Rust holds one by a JNI global reference, so the memory outlives every
 * Rust holder as well as every Kotlin one: no side can free it under the other.
 *
 * Rust reaches this table through rexc_api.buffers() (an appended entry). Every function may be called
 * from any thread; each attaches the thread to the JVM if needed. None is meant for a per-frame path:
 * a buffer is handed over once, then both sides read and write its memory with no call at all.
 */
#ifndef REXC_BUFFERS_H
#define REXC_BUFFERS_H

#include "rexc_android.h"

#ifdef __cplusplus
extern "C" {
#endif

/** Bump for an incompatible change; append-only otherwise (the rule of rexc_api). */
#define REXC_BUFFER_API_VERSION 1

/** A buffer as Rust holds it: an owning global reference, and the memory's address and length. */
typedef struct rexc_buffer_ref {
  void* ref;
  uint8_t* data;
  int64_t len;
} rexc_buffer_ref;

typedef struct rexc_buffer_api {
  uint32_t version;
  uint32_t size;

  /** A new zeroed buffer of `len` bytes, allocated by Kotlin. Returns 0, or -1 with *error set. */
  int32_t (*allocate)(int64_t len, rexc_buffer_ref* out, rexc_error** error);
  /**
   * Takes hold of a RexcBuffer `object` (a local or global reference Kotlin handed over): a new global
   * reference with the memory's address and length. Fails with ERR_REXC_BUFFER_CLOSED when the buffer is
   * closed, ERR_REXC_BUFFER_MISALIGNED when its memory is not 8-aligned.
   */
  int32_t (*adopt)(void* object, rexc_buffer_ref* out, rexc_error** error);
  /** Another owning reference to the same buffer. */
  void* (*retain)(void* ref);
  /** Lets go of a reference. The memory lives on while Kotlin or another reference holds the buffer. */
  void (*release)(void* ref);
  /** Retires the buffer: no new view and no hand-over from now on. Frees nothing. */
  void (*close)(void* ref);
  int32_t (*is_closed)(void* ref);
  /**
   * Records `canonical` as the buffer's layout if it has none. Returns 0 when it now holds that layout,
   * 1 when the buffer is closed, 2 when it holds another layout: then *recorded is that layout's text
   * (free it with rexc_api.string_free).
   */
  int32_t (*record_layout)(void* ref, const char* canonical, char** recorded);

  /* --- Appended entries: the version stays, `size` grows. --- */
  /**
   * The fast check before record_layout, for a layout the caller names by a `key` unique to it in the process (Rust
   * uses its layout descriptor's address): 0 when the buffer is open and `key` is the one layout_remember last
   * stored in it, 1 when the buffer is closed, 2 otherwise (then call record_layout). Two field reads, no text: a
   * buffer's layout never changes once recorded, so a remembered key stays true.
   */
  int32_t (*layout_known)(void* ref, int64_t key);
  /** Stores `key` in the buffer after record_layout returned 0 for its layout. */
  void (*layout_remember)(void* ref, int64_t key);
} rexc_buffer_api;

#ifdef __cplusplus
}

#include <jni.h>

namespace rexc::android::buffers {
  /** Caches the classes and members it uses; called from JNI_OnLoad. False on failure. */
  bool registerNatives(JNIEnv* env);
  /** The table. */
  const rexc_buffer_api* api();
  /** For RexcCore's call path: whether a RexcBuffer object is closed (one field read). */
  bool isClosed(JNIEnv* env, jobject buffer);
  /** For RexcCore's call path: adopt() with the caller's env. */
  int32_t adoptOn(JNIEnv* env, jobject object, rexc_buffer_ref* out, rexc_error** error);
}
#endif

#endif
