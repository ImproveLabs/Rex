// Plain C symbols for bun:ffi and node:ffi. No engine API: the FFI layer converts.
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

void noop(void) {}
int32_t add(int32_t a, int32_t b) { return a + b; }
double add_f64(double a, double b) { return a + b; }

static char ASCII16[17] = "abcdefghijklmnop";
static char NONASCII_UTF8[] = "h\xc3\xa9llo w\xc3\xb6rld \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e!";
static char ASCII1K[1025];
static uint8_t SRC[65536];
static uint8_t SCRATCH[1 << 20];
__attribute__((constructor)) static void init(void) {
  for (int i = 0; i < 1024; i++) ASCII1K[i] = 'a' + i % 26;
  for (int i = 0; i < 65536; i++) SRC[i] = i * 7;
}
uint8_t* scratch(void) { return SCRATCH; }
const char* str_a16(void) { return ASCII16; }
const char* str_u16(void) { return NONASCII_UTF8; }
const char* str_a1k(void) { return ASCII1K; }
const uint8_t* src(void) { return SRC; }
// Native -> JS through the scratch: copy, return the length.
int32_t out_scratch_a16(void) { memcpy(SCRATCH, ASCII16, 16); return 16; }
int32_t out_scratch_u16(void) { memcpy(SCRATCH, NONASCII_UTF8, sizeof NONASCII_UTF8 - 1); return sizeof NONASCII_UTF8 - 1; }
int32_t out_scratch_a1k(void) { memcpy(SCRATCH, ASCII1K, 1024); return 1024; }
// JS -> native: a pointer and a length (bun:ffi passes typed arrays as pointers).
int32_t in_ptr(const uint8_t* p, int32_t len) { return len + p[0] + p[len - 1]; }
int32_t in_scratch(int32_t len) { return len + SCRATCH[0] + SCRATCH[len - 1]; }
int32_t in_cstring(const char* s) { return (int32_t)strlen(s) + s[0]; }
int32_t bytes_scratch(int32_t n) { memcpy(SCRATCH, SRC, n); return n; }
void rec10_scratch(void) {
  static const double v[10] = {1, 2, 3.5, 4, 5, 6.25, 7, 1, 0, 1};
  memcpy(SCRATCH, v, sizeof v);
}
int32_t read10_args(double a, double b, double c, double d, double e, double f, double g, int32_t h, int32_t i, int32_t j) {
  return (int32_t)(a + b + c + d + e + f + g) + h + i + j;
}
static const char* STATE_STR[6] = {"com.example.launcher", "com.example.launcher", "AXTextField", "Search for apps and commands...", NULL, "hello"};
void state_scratch(void) {
  uint8_t* p = SCRATCH;
  for (int i = 0; i < 6; i++) {
    if (!STATE_STR[i]) { *p++ = 255; continue; }
    size_t n = strlen(STATE_STR[i]);
    *p++ = (uint8_t)n;
    memcpy(p, STATE_STR[i], n), p += n;
  }
  *p++ = 1, *p++ = 1;
}
int32_t read10_scratch(void) {
  double* d = (double*)SCRATCH, s = 0;
  for (int i = 0; i < 10; i++) s += d[i];
  return (int32_t)s;
}

// Closures: call a C function pointer (a JSCallback / registered callback) n times.
typedef int32_t (*cb_i32)(int32_t);
int32_t call_n(cb_i32 cb, int32_t n) {
  int32_t s = 0;
  for (int32_t i = 0; i < n; i++) s += cb(i);
  return s;
}

// Async and events from another thread, through a callback the FFI layer makes thread-safe.
typedef void (*cb_void_i32)(int32_t);
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
static int32_t queue[1 << 16], head, tail;
static cb_void_i32 complete;
static int started;
static void* worker(void* arg) {
  (void)arg;
  for (;;) {
    pthread_mutex_lock(&lock);
    while (head == tail) pthread_cond_wait(&cond, &lock);
    int32_t v = queue[head++ & 0xffff];
    pthread_mutex_unlock(&lock);
    complete(v + 1);
  }
  return NULL;
}
void async_open(cb_void_i32 cb) {
  complete = cb;
  if (!started) {
    pthread_t t;
    pthread_create(&t, NULL, worker, NULL);
    pthread_detach(t);
    started = 1;
  }
}
void async_start(int32_t v) {
  pthread_mutex_lock(&lock);
  queue[tail++ & 0xffff] = v;
  pthread_mutex_unlock(&lock);
  pthread_cond_signal(&cond);
}
struct emit { cb_void_i32 cb; int32_t n; };
static void* emitter(void* arg) {
  struct emit* e = arg;
  for (int32_t i = 0; i < e->n; i++) e->cb(i);
  free(e);
  return NULL;
}
void events(cb_void_i32 cb, int32_t n) {
  struct emit* e = malloc(sizeof *e);
  e->cb = cb, e->n = n;
  pthread_t t;
  pthread_create(&t, NULL, emitter, e);
  pthread_detach(t);
}
