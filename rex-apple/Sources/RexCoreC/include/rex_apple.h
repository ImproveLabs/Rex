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

/// The version of `rex_vtable` (REX.md, Appendix B).
#define REX_VTABLE_ABI_VERSION 2

/// What a `rex_member` is.
enum {
  REX_MEMBER_FUNCTION = 0,
  REX_MEMBER_GETTER = 1,
  REX_MEMBER_SETTER = 2,
  /// An event: `entry` is NULL; Rust subscribes by name (`rex_apple_event_subscribe`).
  REX_MEMBER_EVENT = 3,
};

/// How a member's thunk is called (`rex_member.abi`), with `REX_ABI_MAIN_ACTOR` or-ed in for a member isolated to
/// the main actor.
enum {
  /// Scalars in and out as C values, and a last `rex_buf *error`:
  /// `R f(const void *instance, A..., rex_buf *error)`. On failure the thunk writes the error into `*error` (code and
  /// message, as the buffer convention encodes one) and returns zero; on success it leaves `*error` untouched.
  REX_ABI_DIRECT = 0,
  /// `int32_t f(const void *instance, const uint8_t *args, size_t len, rex_buf *out)`: arguments and result encoded.
  REX_ABI_BUFFER = 1,
  /// `void *f(const void *instance, const uint8_t *args, size_t len, void *ctx, rex_complete_fn complete)`: starts a
  /// task, returns its handle (or NULL when it completed at once) and completes through `complete`.
  REX_ABI_ASYNC = 2,
  REX_ABI_MAIN_ACTOR = 0x100,
};

/// One member of a module, as the Spec declares it.
typedef struct rex_member {
  /// The requirement's name (the JavaScript name), `set:<name>` for a property's setter.
  const char *name;
  /// The FNV-1a 64 of the member's canonical text (REX.md, section 10.3), as the Spec pins it.
  uint64_t fingerprint;
  /// The thunk; NULL for an event.
  const void *entry;
  uint32_t kind;
  uint32_t abi;
} rex_member;

/// The table of a module that its `rex_apple_<Class>_vtable` symbol returns. `members` lists the Spec's members in
/// requirement order (Rust-only members included), then its events. Rust binds each member by name and compares its
/// fingerprint once, when the module binds.
typedef struct rex_vtable {
  uint32_t abi_version;
  uint32_t count;
  /// The module's signature string, for the Bun and Node host's drift check (interim: it goes with the scanned
  /// manifest).
  const char *signature;
  /// Returns the module instance that the Rex registry owns, creating it on first use.
  const void *(*instance)(void);
  const rex_member *members;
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
