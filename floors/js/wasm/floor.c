// Freestanding wasm floors: no libc, no wasm-bindgen. Exports take and return scalars;
// strings, bytes and records go through a scratch region JS views directly.
#include <stdint.h>
#define IMPORT(name) __attribute__((import_module("env"), import_name(#name)))
#define EXPORT __attribute__((visibility("default")))

IMPORT(imp) int32_t imp(int32_t);
IMPORT(sink) void sink(int32_t);

static uint8_t scratch[1 << 20];
static uint8_t src[65536];
static const char ascii16[] = "abcdefghijklmnop";
static const char nonascii[] = "h\xc3\xa9llo w\xc3\xb6rld \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e!";
static char ascii1k[1024];

static void copy(uint8_t* d, const uint8_t* s, int32_t n) { __builtin_memcpy(d, s, n); }
void* memcpy(void* d, const void* s, unsigned long n) {
  uint8_t* a = d;
  const uint8_t* b = s;
  while (n--) *a++ = *b++;
  return d;
}

EXPORT void init(void) {
  for (int i = 0; i < 1024; i++) ascii1k[i] = 'a' + i % 26;
  for (int i = 0; i < 65536; i++) src[i] = (uint8_t)(i * 7);
}
EXPORT uint8_t* scratch_ptr(void) { return scratch; }
EXPORT void noop(void) {}
EXPORT int32_t add(int32_t a, int32_t b) { return a + b; }
EXPORT double add_f64(double a, double b) { return a + b; }
// wasm -> JS: n calls to an imported JS function.
EXPORT int32_t call_import_n(int32_t n) {
  int32_t s = 0;
  for (int32_t i = 0; i < n; i++) s += imp(i);
  return s;
}
EXPORT void call_sink_n(int32_t n) {
  for (int32_t i = 0; i < n; i++) sink(i);
}
EXPORT int32_t in_str(int32_t len) { return len + scratch[0] + scratch[len - 1]; }
EXPORT int32_t out_a16(void) { copy(scratch, (const uint8_t*)ascii16, 16); return 16; }
EXPORT int32_t out_u16(void) { copy(scratch, (const uint8_t*)nonascii, sizeof nonascii - 1); return sizeof nonascii - 1; }
EXPORT int32_t out_a1k(void) { copy(scratch, (const uint8_t*)ascii1k, 1024); return 1024; }
// Echo: the bytes are already in the scratch; the body leaves them there.
EXPORT int32_t echo(int32_t len) { return len; }
EXPORT int32_t bytes_out(int32_t n) { copy(scratch, src, n); return n; }
EXPORT int32_t bytes_in(int32_t n) { return n + scratch[0] + scratch[n - 1]; }
EXPORT void rec10_out(void) {
  double* d = (double*)scratch;
  d[0] = 1, d[1] = 2, d[2] = 3.5, d[3] = 4, d[4] = 5, d[5] = 6.25, d[6] = 7, d[7] = 1, d[8] = 0, d[9] = 1;
}
EXPORT int32_t rec10_args(double a, double b, double c, double d, double e, double f, double g, int32_t h, int32_t i, int32_t j) {
  return (int32_t)(a + b + c + d + e + f + g) + h + i + j;
}
EXPORT int32_t rec10_in(void) {
  double* d = (double*)scratch, s = 0;
  for (int i = 0; i < 10; i++) s += d[i];
  return (int32_t)s;
}
// 4-field record into the scratch, the same layout as the Node-API floor.
EXPORT void rec4_out(void) {
  uint8_t* p = scratch;
  *p++ = 5;
  copy(p, (const uint8_t*)"river", 5), p += 5;
  *p++ = 2;
  *p++ = 1, *p++ = 'a';
  *p++ = 2, *p++ = 'b', *p++ = 'b';
  *p++ = 1;
  double s = 2.5;
  copy(scratch + 16, (const uint8_t*)&s, 8);
}
// Handles: a slot table with a free list.
static int32_t slot_value[1 << 20], slot_next[1 << 20], free_head = -1, top;
// When a FinalizationRegistry has not run yet the table would overflow; the benchmark then
// reuses slots from the start (a real table would grow).
EXPORT int32_t handle_new(int32_t v) {
  if (free_head < 0 && top == (1 << 20)) top = 0;
  int32_t h = free_head >= 0 ? free_head : top++;
  if (h == free_head) free_head = slot_next[h];
  slot_value[h] = v;
  return h;
}
EXPORT int32_t handle_get(int32_t h) { return slot_value[h]; }
EXPORT void handle_free(int32_t h) { slot_next[h] = free_head, free_head = h; }
