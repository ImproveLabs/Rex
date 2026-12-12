#ifndef REX_APPLE_H
#define REX_APPLE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

/// A byte buffer that Swift allocates with malloc and the receiver frees with `rex_apple_buf_free`
/// (or libc `free`). `ptr` is NULL when `len` is 0.
typedef struct rex_buf {
  uint8_t *ptr;
  size_t len;
  size_t cap;
} rex_buf;

/// Status codes of every buffer thunk and async completion.
enum {
  REX_OK = 0,
  /// The callee threw. The out buffer holds the encoded error: code (string), message (string).
  REX_ERROR = 1,
  /// The callee's task was cancelled.
  REX_CANCELLED = 2,
  /// The arguments could not be decoded (signature skew between Rust and Swift).
  REX_DECODE_ERROR = 3,
  /// A Rust closure that Swift called was dropped by its Rust owner: the call did nothing.
  REX_DROPPED = 4,
};

/// The table of a module that its `rex_apple_<Module>_vtable` symbol returns. `entries` holds one
/// C function pointer per `@Rex` member, in declaration order; Rust casts each to its signature.
typedef struct rex_vtable {
  uint32_t abi_version;
  uint32_t count;
  /// The member signature string that Rust compares with its own copy at registration.
  const char *signature;
  /// Returns the module instance that the Rex registry owns, creating it on first use.
  const void *(*instance)(void);
  const void *const *entries;
} rex_vtable;

typedef void (*rex_complete_fn)(void *ctx, int32_t status, const uint8_t *ptr, size_t len);
typedef void (*rex_event_fn)(void *ctx, const uint8_t *ptr, size_t len);
typedef void (*rex_drop_fn)(void *ctx);

/// A Rust closure that a `@Rex` member takes, as Swift calls it. `ctx` is the closure, which `drop` releases. The
/// arguments are encoded like a call's; the result (or the error: code, message) is written into `out`, allocated
/// with malloc, which Swift frees.
typedef int32_t (*rex_closure_call_fn)(void *ctx, const uint8_t *args, size_t len, rex_buf *out);
/// The same closure called with primitive arguments and result, when every one is a Bool, Int32, Int, Int64, Float or
/// Double (or the result is Void): no encoding and no allocation. `slots` holds 8 values, one per argument in order:
/// an integer or Bool as its value, a Float or Double as its IEEE bits, zero-extended. On REX_OK `*result` is the
/// result in the same form (0 for Void); otherwise `error` is the code and message, allocated with malloc.
typedef int32_t (*rex_closure_slots_fn)(void *ctx, const int64_t *slots, int64_t *result, rex_buf *error);
/// An async Rust closure: Rust runs the future and calls `complete(complete_ctx, status, ptr, len)` once.
typedef void (*rex_closure_async_fn)(void *ctx, const uint8_t *args, size_t len, void *complete_ctx, rex_complete_fn complete);

#endif
