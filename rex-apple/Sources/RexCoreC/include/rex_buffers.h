#ifndef REX_BUFFERS_H
#define REX_BUFFERS_H

// Rex buffers on Apple platforms: one block of memory that Swift and Rust share without copying
// (DESIGN.md, "Buffers"). A block is a 64-byte header followed by the zeroed, 64-aligned data, with an
// atomic reference count: Swift's `RexBuffer` holds one count, `rex_apple::RexBuffer` holds one, and
// the block is freed when the last is released, on whichever thread releases it.

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct rex_buffer rex_buffer;

/// A new zeroed block of `len` bytes holding one reference, or NULL when memory runs out.
rex_buffer *rex_buffer_new(size_t len);
void rex_buffer_retain(rex_buffer *buffer);
/// Releases one reference; the last frees the block.
void rex_buffer_release(rex_buffer *buffer);
uint8_t *rex_buffer_data(const rex_buffer *buffer);
size_t rex_buffer_len(const rex_buffer *buffer);
/// The number of references held now (tests).
uint32_t rex_buffer_holders(const rex_buffer *buffer);
/// Retires the buffer for new views and calls; memory stays until the last reference goes.
void rex_buffer_close(rex_buffer *buffer);
bool rex_buffer_is_closed(const rex_buffer *buffer);
/// Records `layout` (`len` bytes, canonical text) as the buffer's layout if it has none. Returns 0 when it is
/// recorded now or was the same, 1 when another layout is recorded (`*recorded` then points at it, NUL-terminated,
/// valid while the buffer lives), 2 when the buffer is closed.
int32_t rex_buffer_record_layout(rex_buffer *buffer, const char *layout, size_t len, const char **recorded);
/// The number of blocks alive in the process (tests: memory freed after the last reference).
int64_t rex_buffer_live_blocks(void);

// Per-field access for the generated Swift views: same-width relaxed atomics, and Acquire/Release for
// `sync` fields (the contract of `rex_buffer`, which Rust's views follow too). Each is one load or store.
#define REX_BUFFER_ACCESS(width, type)                                                                         \
  static inline type rex_load_##width(const void *at) {                                                       \
    return __atomic_load_n((const type *)at, __ATOMIC_RELAXED);                                                \
  }                                                                                                            \
  static inline void rex_store_##width(void *at, type value) { __atomic_store_n((type *)at, value, __ATOMIC_RELAXED); } \
  static inline type rex_load_acquire_##width(const void *at) {                                               \
    return __atomic_load_n((const type *)at, __ATOMIC_ACQUIRE);                                                \
  }                                                                                                            \
  static inline void rex_store_release_##width(void *at, type value) {                                        \
    __atomic_store_n((type *)at, value, __ATOMIC_RELEASE);                                                     \
  }

REX_BUFFER_ACCESS(u8, uint8_t)
REX_BUFFER_ACCESS(u16, uint16_t)
REX_BUFFER_ACCESS(u32, uint32_t)
REX_BUFFER_ACCESS(u64, uint64_t)

#undef REX_BUFFER_ACCESS

#endif
