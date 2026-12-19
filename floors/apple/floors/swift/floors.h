// The C shapes shared by floors.rs and Floors.swift. Swift imports them through -import-objc-header, so a struct
// here is a Swift value type with C layout: Swift reads it in place, with no conversion.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct fl_str {
  const uint8_t *ptr;
  intptr_t len;
} fl_str;

// The record {String, [String], Bool, Double?} as borrowed views.
typedef struct fl_item {
  fl_str text;
  const fl_str *tags;
  intptr_t tags_len;
  bool pinned;
  bool has_score;
  double score;
} fl_item;

// A scalar-only record (24 bytes: not an HFA, so the C ABI passes it in memory).
typedef struct fl_sample {
  int32_t id;
  bool ok;
  double x;
  double y;
} fl_sample;

// A small scalar record that fits in registers (an HFA of two doubles).
typedef struct fl_point {
  double x;
  double y;
} fl_point;

typedef struct fl_event {
  int32_t kind;
  double x;
  double y;
} fl_event;

typedef struct fl_event_s {
  int32_t kind;
  double x;
  double y;
  fl_str name;
} fl_event_s;

typedef void (*fl_done)(void *ctx, intptr_t value);
typedef intptr_t (*fl_step)(void *ctx, intptr_t value);
typedef void (*fl_bytes_cb)(void *ctx, const uint8_t *ptr, intptr_t len);
typedef void (*fl_item_cb)(void *ctx, const fl_item *item);
typedef void (*fl_samples_cb)(void *ctx, const fl_sample *ptr, intptr_t len);
typedef void (*fl_event_cb)(void *ctx, const fl_event *event);
typedef void (*fl_event_s_cb)(void *ctx, const fl_event_s *event);
typedef void (*fl_task_body)(void *ctx);
