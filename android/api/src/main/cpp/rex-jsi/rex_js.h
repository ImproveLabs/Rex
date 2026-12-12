#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Append entries and check size before use. Bump the version for incompatible changes.
#define REX_JS_VERSION 1

typedef struct RexJsCall RexJsCall;
typedef const void* RexJsHandle;
typedef struct {
  const uint8_t* data;
  size_t len;
} RexJsSpan;

// Ownership transfers even on failure. The host releases exactly once, possibly on another thread.
typedef struct {
  uint8_t* data;
  size_t len;
  size_t capacity;
  void (*release)(uint8_t*, size_t, size_t);
} RexJsOwnedBytes;

// Handles live until the call returns. NULL or false signals failure. Output spans are borrowed
// until the next table operation. kind: undefined, null, boolean, number, string, bigint, object,
// symbol (0..7). intern returns a process-wide nonzero index, resolved separately per runtime.
// No exceptions or panics may cross this boundary.
typedef struct {
  uint32_t size;
  uint32_t version;
  RexJsHandle (*argument)(RexJsCall*, size_t);
  uint8_t (*kind)(RexJsCall*, RexJsHandle);
  bool (*number)(RexJsCall*, RexJsHandle, double*);
  bool (*boolean)(RexJsCall*, RexJsHandle, bool*);
  bool (*bigint)(RexJsCall*, RexJsHandle, uint64_t*);
  // When wide is true the returned span holds aligned UTF-16 units and len counts units.
  bool (*string)(RexJsCall*, RexJsHandle, RexJsSpan*, bool* wide);
  bool (*date)(RexJsCall*, RexJsHandle, double*);
  bool (*bytes)(RexJsCall*, RexJsHandle, RexJsSpan*);
  bool (*object)(RexJsCall*, RexJsHandle);
  bool (*length)(RexJsCall*, RexJsHandle, size_t*);
  // Fill the entire destination or return the first invalid value without repeating getters.
  bool (*numbers)(RexJsCall*, RexJsHandle, double*, size_t, RexJsHandle* invalid);
  RexJsHandle (*item)(RexJsCall*, RexJsHandle, size_t);
  size_t (*intern)(RexJsCall*, RexJsSpan);
  RexJsHandle (*get)(RexJsCall*, RexJsHandle, size_t);
  RexJsHandle (*keys)(RexJsCall*, RexJsHandle);
  RexJsHandle (*lookup)(RexJsCall*, RexJsHandle, RexJsSpan);
  RexJsHandle (*undefined)(RexJsCall*);
  RexJsHandle (*null_value)(RexJsCall*);
  RexJsHandle (*make_number)(RexJsCall*, double);
  RexJsHandle (*make_boolean)(RexJsCall*, bool);
  RexJsHandle (*make_bigint)(RexJsCall*, uint64_t);
  RexJsHandle (*make_string)(RexJsCall*, RexJsSpan, bool);
  RexJsHandle (*make_date)(RexJsCall*, double);
  RexJsHandle (*make_bytes)(RexJsCall*, RexJsOwnedBytes);
  RexJsHandle (*make_object)(RexJsCall*);
  RexJsHandle (*make_list)(RexJsCall*, size_t);
  bool (*set_item)(RexJsCall*, RexJsHandle, size_t, RexJsHandle);
  bool (*set)(RexJsCall*, RexJsHandle, size_t, RexJsHandle);
  bool (*insert)(RexJsCall*, RexJsHandle, RexJsSpan, RexJsHandle);
  void (*raise)(RexJsCall*, RexJsSpan, RexJsSpan);
} RexJsApi;

typedef struct {
  RexJsSpan name;
  uint32_t arity;
  RexJsHandle (*invoke)(const RexJsApi*, RexJsCall*);
} RexJsMember;

typedef struct {
  uint32_t size;
  uint32_t version;
  RexJsSpan name;
  RexJsSpan fingerprint;
  const RexJsMember* members;
  size_t count;
} RexJsModule;

// Static descriptors. Returns count on success, the duplicate index or SIZE_MAX on failure.
__attribute__((visibility("default"))) size_t rex_js_register(const RexJsModule* const* modules,
                                                              size_t count);

#ifdef __cplusplus
}
#endif
