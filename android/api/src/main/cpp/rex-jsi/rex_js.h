#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Append entries and check size before use. Bump the version for incompatible
// changes.
#define REX_JS_VERSION 2

typedef struct RexJsCall RexJsCall;
typedef const void *RexJsHandle;
typedef struct {
  const uint8_t *data;
  size_t len;
} RexJsSpan;

// Ownership transfers even on failure. The host releases exactly once, possibly
// on another thread.
typedef struct {
  uint8_t *data;
  size_t len;
  size_t capacity;
  void (*release)(uint8_t *, size_t, size_t);
} RexJsOwnedBytes;

typedef struct RexJsModule RexJsModule;
typedef struct RexJsApi RexJsApi;
typedef struct {
  void *data;
  void (*release)(void *);
} RexJsOwned;

// Either run (on JS) or release (anywhere) consumes payload, exactly once.
typedef struct {
  RexJsOwned payload;
  RexJsHandle (*run)(void *, const RexJsApi *, RexJsCall *);
} RexJsJob;

// Handles live until the call returns. NULL or false signals failure. Output
// spans are borrowed until the next table operation. kind: undefined, null,
// boolean, number, string, bigint, object, symbol (0..7). intern returns a
// process-wide nonzero index, resolved separately per runtime. No exceptions or
// panics may cross this boundary.
struct RexJsApi {
  uint32_t size;
  uint32_t version;
  RexJsHandle (*argument)(RexJsCall *, size_t);
  uint8_t (*kind)(RexJsCall *, RexJsHandle);
  bool (*number)(RexJsCall *, RexJsHandle, double *);
  bool (*boolean)(RexJsCall *, RexJsHandle, bool *);
  bool (*bigint)(RexJsCall *, RexJsHandle, uint64_t *);
  // When wide is true the returned span holds aligned UTF-16 units and len
  // counts units.
  bool (*string)(RexJsCall *, RexJsHandle, RexJsSpan *, bool *wide);
  bool (*date)(RexJsCall *, RexJsHandle, double *);
  bool (*bytes)(RexJsCall *, RexJsHandle, RexJsSpan *);
  bool (*object)(RexJsCall *, RexJsHandle);
  bool (*length)(RexJsCall *, RexJsHandle, size_t *);
  // Fill the entire destination or return the first invalid value without
  // repeating getters.
  bool (*numbers)(RexJsCall *, RexJsHandle, double *, size_t,
                  RexJsHandle *invalid);
  RexJsHandle (*item)(RexJsCall *, RexJsHandle, size_t);
  size_t (*intern)(RexJsCall *, RexJsSpan);
  RexJsHandle (*get)(RexJsCall *, RexJsHandle, size_t);
  RexJsHandle (*keys)(RexJsCall *, RexJsHandle);
  RexJsHandle (*lookup)(RexJsCall *, RexJsHandle, RexJsSpan);
  RexJsHandle (*undefined)(RexJsCall *);
  RexJsHandle (*null_value)(RexJsCall *);
  RexJsHandle (*make_number)(RexJsCall *, double);
  RexJsHandle (*make_boolean)(RexJsCall *, bool);
  RexJsHandle (*make_bigint)(RexJsCall *, uint64_t);
  RexJsHandle (*make_string)(RexJsCall *, RexJsSpan, bool);
  RexJsHandle (*make_date)(RexJsCall *, double);
  RexJsHandle (*make_bytes)(RexJsCall *, RexJsOwnedBytes);
  RexJsHandle (*make_object)(RexJsCall *);
  RexJsHandle (*make_list)(RexJsCall *, size_t);
  bool (*set_item)(RexJsCall *, RexJsHandle, size_t, RexJsHandle);
  bool (*set)(RexJsCall *, RexJsHandle, size_t, RexJsHandle);
  bool (*insert)(RexJsCall *, RexJsHandle, RexJsSpan, RexJsHandle);
  void (*raise)(RexJsCall *, RexJsSpan, RexJsSpan);
  RexJsHandle (*receiver)(RexJsCall *);
  RexJsHandle (*wrap)(RexJsCall *, const RexJsModule *, RexJsOwned);
  void *(*unwrap)(RexJsCall *, RexJsHandle, const RexJsModule *,
                  bool *disposed);
  // listen and start give Rust a ticket to a held function set or deferred.
  void *(*listen)(RexJsCall *, RexJsHandle, const RexJsSpan *, size_t);
  bool (*notify)(RexJsCall *, const RexJsHandle *, size_t);
  void *(*start)(RexJsCall *, RexJsOwned cancel);
  // Only these last two can run on other threads. Release follows the final
  // post.
  void (*post)(void *, uint32_t, RexJsJob);
  void (*release)(void *);
};

typedef struct {
  RexJsSpan name;
  uint32_t arity;
  uint32_t flags; // 1 async, 2 getter
  RexJsHandle (*invoke)(const RexJsApi *, RexJsCall *);
} RexJsMember;

struct RexJsModule {
  uint32_t size;
  uint32_t version;
  RexJsSpan name;
  uint64_t (*fingerprint)(void);
  const RexJsMember *members;
  size_t count;
};

// Static descriptors. Returns count on success, the duplicate index or SIZE_MAX
// on failure.
__attribute__((visibility("default"))) size_t
rex_js_register(const RexJsModule *const *modules, size_t count);

#ifdef __cplusplus
}
#endif
