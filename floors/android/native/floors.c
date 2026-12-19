// Floors for the Rust <-> Kotlin operations Rexc exposes, measured without Rexc.
// The native side is C: Rust's JNI calls go through the same JNIEnv function table, so the floor
// of a JNI operation is the same whichever language makes it. Built for HotSpot (macOS dylib) and
// ART (arm64 .so); see ../build.sh.
#include <jni.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <pthread.h>
#include <time.h>
#include <stdatomic.h>

#ifdef __ANDROID__
// @CriticalNative methods receive neither JNIEnv nor jclass on ART.
#define CA
#define CA0 void
#else
// HotSpot ignores the annotation: the same methods get the usual two leading arguments.
#define CA JNIEnv *e_, jclass c_,
#define CA0 JNIEnv *e_, jclass c_
#endif

#if defined(__linux__)
#include <linux/futex.h>
#include <sys/syscall.h>
#include <unistd.h>
#elif defined(__APPLE__)
extern int __ulock_wait(uint32_t op, void *addr, uint64_t value, uint32_t timeout);
extern int __ulock_wake(uint32_t op, void *addr, uint64_t wake_value);
#endif

#define NOINLINE __attribute__((noinline))

static void fwait(_Atomic uint32_t *a, uint32_t v) {
#if defined(__linux__)
  syscall(SYS_futex, (uint32_t *)a, FUTEX_WAIT_PRIVATE, v, NULL, NULL, 0);
#elif defined(__APPLE__)
  __ulock_wait(1 | 0x01000000, (void *)a, v, 0);
#endif
}
static void fwake(_Atomic uint32_t *a) {
#if defined(__linux__)
  syscall(SYS_futex, (uint32_t *)a, FUTEX_WAKE_PRIVATE, 1, NULL, NULL, 0);
#elif defined(__APPLE__)
  __ulock_wake(1 | 0x01000000, (void *)a, 0);
#endif
}
static int64_t now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static JavaVM *vm;
static jclass clsT, clsS, clsM, clsArrayList, clsDouble, clsString, clsList, clsAsync, clsAdder, clsIAdder, clsN;
static jmethodID mAdd, mAddV, mAddI, mTakeStr, mTakeBufUtf8, mTakeBufLatin1, mTakeBytesUtf8, mTakeBytes, mTakeDbb,
    mTakeTb, mTakeS, mTakeSFlat, mTakeSFlatBuild, mTakeSBuf, mTakeSBufBuild, mTakeM, mTakeMFlat, mTakeMBuf, mTakeSArr,
    mTakeSList, mTakeSListBuf, mTakeSListBufNoObj, ctorS, ctorM, ctorArrayList, mArrayListAdd, mDoubleValueOf,
    mListSize, mListGet, mAsync[8], mTakeNmUtf8, mTakeNmLatin1, mTakeMNm;
static jfieldID fS[10], fMname, fMtags, fMflag, fMscore, fDoubleValue, fFnHandle, fFnHandleFast;
static jobject adder;
static uint8_t *tb; // the "thread buffer": 1 MiB, wrapped once in a direct ByteBuffer
static jobject tbBuf;
static uint8_t *scratch; // native destination for copies
static uint8_t *nm;      // ART only: a non-movable byte[] (VMRuntime.newNonMovableArray), pinned for life
static int32_t *nmi;     // ART only: a non-movable int[]
static volatile int64_t sink;

// ---- test strings: 0 ascii16, 1 cyrillic16 (32 B), 2 ascii1k, 3 cyrillic 1 KiB (512 chars) ----
static char *sp[4];
static int sl[4];
static void make_strings(void) {
  for (int k = 0; k < 4; k++) sp[k] = malloc(2048);
  memcpy(sp[0], "abcdefghijklmnop", 16); sl[0] = 16;
  int o = 0;
  for (int i = 0; i < 16; i++) { uint32_t c = 0x430 + i; sp[1][o++] = 0xC0 | (c >> 6); sp[1][o++] = 0x80 | (c & 63); }
  sl[1] = o;
  for (int i = 0; i < 1024; i++) sp[2][i] = 'a' + i % 26;
  sl[2] = 1024;
  o = 0;
  for (int i = 0; i < 512; i++) { uint32_t c = 0x430 + i % 32; sp[3][o++] = 0xC0 | (c >> 6); sp[3][o++] = 0x80 | (c & 63); }
  sl[3] = o;
  for (int k = 0; k < 4; k++) sp[k][sl[k]] = 0;
}

static int utf8_to_utf16(const uint8_t *s, int n, uint16_t *out) {
  int o = 0;
  for (int i = 0; i < n;) {
    uint8_t c = s[i];
    if (c < 0x80) { out[o++] = c; i++; }
    else if (c < 0xE0) { out[o++] = ((c & 31) << 6) | (s[i + 1] & 63); i += 2; }
    else if (c < 0xF0) { out[o++] = ((c & 15) << 12) | ((s[i + 1] & 63) << 6) | (s[i + 2] & 63); i += 3; }
    else {
      uint32_t cp = ((c & 7) << 18) | ((s[i + 1] & 63) << 12) | ((s[i + 2] & 63) << 6) | (s[i + 3] & 63);
      cp -= 0x10000; out[o++] = 0xD800 | (cp >> 10); out[o++] = 0xDC00 | (cp & 1023); i += 4;
    }
  }
  return o;
}
static int utf16_to_utf8(const uint16_t *s, int n, uint8_t *out) {
  int o = 0;
  for (int i = 0; i < n; i++) {
    uint32_t c = s[i];
    if (c < 0x80) out[o++] = c;
    else if (c < 0x800) { out[o++] = 0xC0 | (c >> 6); out[o++] = 0x80 | (c & 63); }
    else if (c >= 0xD800 && c < 0xDC00 && i + 1 < n) {
      uint32_t cp = 0x10000 + ((c - 0xD800) << 10) + (s[++i] - 0xDC00);
      out[o++] = 0xF0 | (cp >> 18); out[o++] = 0x80 | ((cp >> 12) & 63); out[o++] = 0x80 | ((cp >> 6) & 63); out[o++] = 0x80 | (cp & 63);
    } else { out[o++] = 0xE0 | (c >> 12); out[o++] = 0x80 | ((c >> 6) & 63); out[o++] = 0x80 | (c & 63); }
  }
  return o;
}

// ---- closures and listeners: a handle is a pointer to one of these ----
typedef struct { int32_t a; int64_t b; uint8_t c, d, e, f, g, h; int32_t i, j; } SRec; // 32 bytes, matches the buffer layout
typedef struct { jint (*fn)(void *, jint); jboolean (*rec)(void *, const SRec *); void (*ev)(void *, jint, jdouble);
                 void (*evs)(void *, const uint8_t *, int); void *data; } Closure;
static int64_t evAcc;
static NOINLINE jint add1(void *d, jint x) { (void)d; return x + 1; }
static NOINLINE jboolean recFn(void *d, const SRec *s) { (void)d; return (s->a + s->i + s->j + (int32_t)s->b + s->c) & 1; }
static NOINLINE void evFn(void *d, jint a, jdouble b) { (void)d; evAcc += a + (int64_t)b; }
static NOINLINE void evsFn(void *d, const uint8_t *p, int n) { (void)d; evAcc += n + p[0]; }
static Closure theClosure = {add1, recFn, evFn, evsFn, 0};

// ======================= 1. Rust -> Kotlin sync call =======================
static __thread JNIEnv *tlsEnv;
static jlong JNICALL loopCall(JNIEnv *env, jclass c, jint n, jint mode) {
  int64_t s = 0;
  jvalue a[2];
  tlsEnv = env;
  for (int i = 0; i < n; i++) {
    a[0].i = i; a[1].i = 1;
    switch (mode) {
    case 0: s += (*env)->CallStaticIntMethodA(env, clsT, mAdd, a); break;
    case 1: s += (*env)->CallStaticIntMethod(env, clsT, mAdd, i, 1); break;
    case 2: s += (*env)->CallIntMethodA(env, adder, mAddV, a); break;
    case 3: s += (*env)->CallNonvirtualIntMethodA(env, adder, clsAdder, mAddV, a); break;
    case 4: s += (*env)->CallIntMethodA(env, adder, mAddI, a); break;
    case 5: { JNIEnv *e; (*vm)->GetEnv(vm, (void **)&e, JNI_VERSION_1_6); s += (*e)->CallStaticIntMethodA(e, clsT, mAdd, a); } break;
    case 6: { JNIEnv *e; (*vm)->AttachCurrentThreadAsDaemon(vm, (void *)&e, NULL); s += (*e)->CallStaticIntMethodA(e, clsT, mAdd, a); } break;
    case 7: { JNIEnv *e; (*vm)->AttachCurrentThread(vm, (void *)&e, NULL); s += (*e)->CallStaticIntMethodA(e, clsT, mAdd, a); } break;
    case 8: { JNIEnv *e = tlsEnv; s += (*e)->CallStaticIntMethodA(e, clsT, mAdd, a); } break;
    case 9: { JNIEnv *e; (*vm)->GetEnv(vm, (void **)&e, JNI_VERSION_1_6); s += (intptr_t)e & 1; } break;
    case 10: { JNIEnv *e; (*vm)->AttachCurrentThreadAsDaemon(vm, (void *)&e, NULL); s += (intptr_t)e & 1; } break;
    case 11: { JNIEnv *e; (*vm)->AttachCurrentThread(vm, (void *)&e, NULL); s += (intptr_t)e & 1; } break;
    case 12: { JNIEnv *e = *(JNIEnv *volatile *)&tlsEnv; s += (intptr_t)e & 1; } break;
    }
  }
  return s;
}

// ======================= 2. Kotlin -> Rust call =======================
static jint JNICALL nAdd(JNIEnv *e, jclass c, jint a, jint b) { return a + b; }
static jint JNICALL nAddFast(JNIEnv *e, jclass c, jint a, jint b) { return a + b; }
static jint JNICALL nAddCrit(CA jint a, jint b) { return a + b; }

// ======================= 3. strings =======================
static jlong JNICALL strToK(JNIEnv *env, jclass c, jint n, jint which, jint mode) {
  int64_t s = 0;
  const char *p = sp[which];
  int len = sl[which];
  uint16_t *u16 = (uint16_t *)scratch;
  for (int i = 0; i < n; i++) {
    jvalue a[1];
    switch (mode) {
    case 0: { jstring js = (*env)->NewStringUTF(env, p); a[0].l = js; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeStr, a); (*env)->DeleteLocalRef(env, js); } break;
    case 1: { int m = utf8_to_utf16((const uint8_t *)p, len, u16); jstring js = (*env)->NewString(env, u16, m); a[0].l = js; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeStr, a); (*env)->DeleteLocalRef(env, js); } break;
    case 2: memcpy(tb, p, len); a[0].i = len; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeBufUtf8, a); break;
    case 3: memcpy(tb, p, len); a[0].i = len; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeBufLatin1, a); break;
    case 4: { jbyteArray b = (*env)->NewByteArray(env, len); (*env)->SetByteArrayRegion(env, b, 0, len, (const jbyte *)p); a[0].l = b; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeBytesUtf8, a); (*env)->DeleteLocalRef(env, b); } break;
    case 5: { jstring js = (*env)->NewStringUTF(env, p); s += (intptr_t)js & 1; (*env)->DeleteLocalRef(env, js); } break;
    case 6: { int m = utf8_to_utf16((const uint8_t *)p, len, u16); jstring js = (*env)->NewString(env, u16, m); s += (intptr_t)js & 1; (*env)->DeleteLocalRef(env, js); } break;
    case 7: memcpy(nm, p, len); a[0].i = len; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeNmUtf8, a); break;
    case 8: memcpy(nm, p, len); a[0].i = len; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeNmLatin1, a); break;
    }
  }
  return s;
}
// Kotlin -> Rust: each leaves the UTF-8 bytes (or a view of them) in native hands and returns the byte count.
static jint JNICALL sUtfChars(JNIEnv *env, jclass c, jstring s) {
  const char *p = (*env)->GetStringUTFChars(env, s, NULL);
  int n = (int)strlen(p);
  sink += p[0];
  (*env)->ReleaseStringUTFChars(env, s, p);
  return n;
}
static jint JNICALL sCritical(JNIEnv *env, jclass c, jstring s) {
  jsize n = (*env)->GetStringLength(env, s);
  const jchar *p = (*env)->GetStringCritical(env, s, NULL);
  int m = utf16_to_utf8(p, n, scratch);
  (*env)->ReleaseStringCritical(env, s, p);
  return m;
}
static jint JNICALL sChars(JNIEnv *env, jclass c, jstring s) {
  jsize n = (*env)->GetStringLength(env, s);
  const jchar *p = (*env)->GetStringChars(env, s, NULL);
  int m = utf16_to_utf8(p, n, scratch);
  (*env)->ReleaseStringChars(env, s, p);
  return m;
}
static jint JNICALL sRegion(JNIEnv *env, jclass c, jstring s) {
  jsize n = (*env)->GetStringLength(env, s);
  uint16_t buf[1100];
  (*env)->GetStringRegion(env, s, 0, n, buf);
  return utf16_to_utf8(buf, n, scratch);
}
static jint JNICALL sUtfRegion(JNIEnv *env, jclass c, jstring s) {
  jsize n = (*env)->GetStringLength(env, s);
  jsize m = (*env)->GetStringUTFLength(env, s);
  (*env)->GetStringUTFRegion(env, s, 0, n, (char *)scratch);
  return m;
}

// ======================= 4. bytes =======================
static jlong JNICALL bytesToK(JNIEnv *env, jclass c, jint n, jint size, jint mode) {
  int64_t s = 0;
  jvalue a[1];
  for (int i = 0; i < n; i++) {
    switch (mode) {
    case 0: { jbyteArray b = (*env)->NewByteArray(env, size); (*env)->SetByteArrayRegion(env, b, 0, size, (const jbyte *)scratch); a[0].l = b; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeBytes, a); (*env)->DeleteLocalRef(env, b); } break;
    case 1: { jobject b = (*env)->NewDirectByteBuffer(env, scratch, size); a[0].l = b; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeDbb, a); (*env)->DeleteLocalRef(env, b); } break;
    case 2: memcpy(tb, scratch, size); a[0].i = size; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeTb, a); break;
    }
  }
  return s;
}
static jint JNICALL bRegion(JNIEnv *env, jclass c, jbyteArray b) {
  jsize n = (*env)->GetArrayLength(env, b);
  (*env)->GetByteArrayRegion(env, b, 0, n, (jbyte *)scratch);
  return n + scratch[n - 1];
}
static jint JNICALL bCritical(JNIEnv *env, jclass c, jbyteArray b) {
  jsize n = (*env)->GetArrayLength(env, b);
  uint8_t *p = (*env)->GetPrimitiveArrayCritical(env, b, NULL);
  int r = n + p[n - 1];
  (*env)->ReleasePrimitiveArrayCritical(env, b, p, JNI_ABORT);
  return r;
}
static jint JNICALL bElements(JNIEnv *env, jclass c, jbyteArray b) {
  jsize n = (*env)->GetArrayLength(env, b);
  jbyte *p = (*env)->GetByteArrayElements(env, b, NULL);
  int r = n + p[n - 1];
  (*env)->ReleaseByteArrayElements(env, b, p, JNI_ABORT);
  return r;
}
static jint JNICALL dbbAddr(JNIEnv *env, jclass c, jobject b) {
  uint8_t *p = (*env)->GetDirectBufferAddress(env, b);
  jlong n = (*env)->GetDirectBufferCapacity(env, b);
  return (jint)n + p[0];
}
static jint JNICALL tbTake(CA jint len) { return len + tb[len - 1]; }

// ======================= 5. records =======================
static void writeS(uint8_t *p, int k) {
  SRec *r = (SRec *)p;
  r->a = k; r->b = (int64_t)k << 20; r->c = 1; r->d = 0; r->e = 1; r->f = 0; r->g = 1; r->h = k & 1; r->i = 7; r->j = k + 3;
}
static jobject newS(JNIEnv *env, int k) {
  jvalue v[10];
  v[0].i = k; v[1].j = (int64_t)k << 20; v[2].z = 1; v[3].z = 0; v[4].z = 1; v[5].z = 0; v[6].z = 1; v[7].z = k & 1; v[8].i = 7; v[9].i = k + 3;
  return (*env)->NewObjectA(env, clsS, ctorS, v);
}
static jlong JNICALL sToK(JNIEnv *env, jclass c, jint n, jint mode) {
  int64_t s = 0;
  for (int i = 0; i < n; i++) {
    jvalue v[10];
    switch (mode) {
    case 0: { jobject o = newS(env, i); v[0].l = o; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeS, v); (*env)->DeleteLocalRef(env, o); } break;
    case 1: case 2:
      v[0].i = i; v[1].j = (int64_t)i << 20; v[2].z = 1; v[3].z = 0; v[4].z = 1; v[5].z = 0; v[6].z = 1; v[7].z = i & 1; v[8].i = 7; v[9].i = i + 3;
      s += (*env)->CallStaticIntMethodA(env, clsT, mode == 1 ? mTakeSFlat : mTakeSFlatBuild, v); break;
    case 3: case 4: writeS(tb, i); s += (*env)->CallStaticIntMethodA(env, clsT, mode == 3 ? mTakeSBuf : mTakeSBufBuild, v); break;
    }
  }
  return s;
}
static jint JNICALL sObjFromK(JNIEnv *env, jclass c, jobject o) {
  int64_t s = (*env)->GetIntField(env, o, fS[0]) + (*env)->GetLongField(env, o, fS[1]);
  for (int k = 2; k < 8; k++) s += (*env)->GetBooleanField(env, o, fS[k]);
  s += (*env)->GetIntField(env, o, fS[8]) + (*env)->GetIntField(env, o, fS[9]);
  return (jint)s;
}
static jint JNICALL sFlat(JNIEnv *e, jclass c, jint a, jlong b, jboolean c1, jboolean d, jboolean e1, jboolean f, jboolean g, jboolean h, jint i, jint j) {
  return a + (jint)b + c1 + d + e1 + f + g + h + i + j;
}
static jint JNICALL sFlatFast(JNIEnv *e, jclass c, jint a, jlong b, jboolean c1, jboolean d, jboolean e1, jboolean f, jboolean g, jboolean h, jint i, jint j) {
  return a + (jint)b + c1 + d + e1 + f + g + h + i + j;
}
static jint JNICALL sFlatCrit(CA jint a, jlong b, jboolean c1, jboolean d, jboolean e1, jboolean f, jboolean g, jboolean h, jint i, jint j) {
  return a + (jint)b + c1 + d + e1 + f + g + h + i + j;
}
static jint JNICALL sBufCrit(CA0) {
  const SRec *r = (const SRec *)tb;
  return r->a + (jint)r->b + r->c + r->d + r->e + r->f + r->g + r->h + r->i + r->j;
}
static const char *TAGS[3] = {"tag-one!", "tag-two!", "tag-3333"};
static const char *MNAME = "abcdefghijklmnop";
static jlong JNICALL mToK(JNIEnv *env, jclass c, jint n, jint mode) {
  int64_t s = 0;
  for (int i = 0; i < n; i++) {
    jvalue v[5];
    if (mode == 0) {
      jstring name = (*env)->NewStringUTF(env, MNAME);
      v[0].i = 3;
      jobject list = (*env)->NewObjectA(env, clsArrayList, ctorArrayList, v);
      for (int k = 0; k < 3; k++) { jstring t = (*env)->NewStringUTF(env, TAGS[k]); v[0].l = t; (*env)->CallBooleanMethodA(env, list, mArrayListAdd, v); (*env)->DeleteLocalRef(env, t); }
      v[0].d = 2.5 + i;
      jobject score = (*env)->CallStaticObjectMethodA(env, clsDouble, mDoubleValueOf, v);
      v[0].l = name; v[1].l = list; v[2].z = 1; v[3].l = score;
      jobject m = (*env)->NewObjectA(env, clsM, ctorM, v);
      v[0].l = m;
      s += (*env)->CallStaticIntMethodA(env, clsT, mTakeM, v);
      (*env)->DeleteLocalRef(env, m); (*env)->DeleteLocalRef(env, score); (*env)->DeleteLocalRef(env, list); (*env)->DeleteLocalRef(env, name);
    } else if (mode == 1) {
      jstring name = (*env)->NewStringUTF(env, MNAME);
      jobjectArray arr = (*env)->NewObjectArray(env, 3, clsString, NULL);
      for (int k = 0; k < 3; k++) { jstring t = (*env)->NewStringUTF(env, TAGS[k]); (*env)->SetObjectArrayElement(env, arr, k, t); (*env)->DeleteLocalRef(env, t); }
      v[0].l = name; v[1].l = arr; v[2].z = 1; v[3].z = 1; v[4].d = 2.5 + i;
      s += (*env)->CallStaticIntMethodA(env, clsT, mTakeMFlat, v);
      (*env)->DeleteLocalRef(env, arr); (*env)->DeleteLocalRef(env, name);
    } else {
      uint8_t *base = mode == 3 ? nm : tb;
      uint8_t *p = base;
      uint32_t l = 16; memcpy(p, &l, 4); memcpy(p + 4, MNAME, 16); p += 20;
      uint32_t cnt = 3; memcpy(p, &cnt, 4); p += 4;
      for (int k = 0; k < 3; k++) { l = 8; memcpy(p, &l, 4); memcpy(p + 4, TAGS[k], 8); p += 12; }
      *p++ = 1; *p++ = 1; double d = 2.5 + i; memcpy(p, &d, 8); p += 8;
      v[0].i = (jint)(p - base);
      s += (*env)->CallStaticIntMethodA(env, clsT, mode == 3 ? mTakeMNm : mTakeMBuf, v);
    }
  }
  return s;
}
static int strUtf8(JNIEnv *env, jstring s) { // the cheapest full read of a short string into native memory
  jsize n = (*env)->GetStringLength(env, s);
  jsize m = (*env)->GetStringUTFLength(env, s);
  (*env)->GetStringUTFRegion(env, s, 0, n, (char *)scratch);
  return m;
}
static jint JNICALL mObjFromK(JNIEnv *env, jclass c, jobject m) {
  int s = 0;
  jstring name = (*env)->GetObjectField(env, m, fMname);
  s += strUtf8(env, name); (*env)->DeleteLocalRef(env, name);
  jobject tags = (*env)->GetObjectField(env, m, fMtags);
  jint cnt = (*env)->CallIntMethodA(env, tags, mListSize, NULL);
  for (int k = 0; k < cnt; k++) { jvalue v[1]; v[0].i = k; jstring t = (*env)->CallObjectMethodA(env, tags, mListGet, v); s += strUtf8(env, t); (*env)->DeleteLocalRef(env, t); }
  (*env)->DeleteLocalRef(env, tags);
  s += (*env)->GetBooleanField(env, m, fMflag);
  jobject sc = (*env)->GetObjectField(env, m, fMscore);
  if (sc) { s += (int)(*env)->GetDoubleField(env, sc, fDoubleValue); (*env)->DeleteLocalRef(env, sc); }
  return s;
}
static jint JNICALL mFlatFromK(JNIEnv *env, jclass c, jstring name, jobjectArray tags, jboolean flag, jboolean has, jdouble score) {
  int s = strUtf8(env, name);
  jsize cnt = (*env)->GetArrayLength(env, tags);
  for (int k = 0; k < cnt; k++) { jstring t = (*env)->GetObjectArrayElement(env, tags, k); s += strUtf8(env, t); (*env)->DeleteLocalRef(env, t); }
  return s + flag + (has ? (int)score : 0);
}
static jint JNICALL mBufCrit(CA jint len) { // walk the record in the buffer as Rust would (views, no copies)
  const uint8_t *p = tb;
  uint32_t l; int s = 0;
  memcpy(&l, p, 4); s += l + p[4]; p += 4 + l;
  uint32_t cnt; memcpy(&cnt, p, 4); p += 4;
  for (uint32_t k = 0; k < cnt; k++) { memcpy(&l, p, 4); s += l + p[4]; p += 4 + l; }
  s += *p++;
  if (*p++) { double d; memcpy(&d, p, 8); s += (int)d; }
  return s + len;
}
static jlong JNICALL sListToK(JNIEnv *env, jclass c, jint n, jint mode) {
  int64_t s = 0;
  jvalue v[1];
  for (int i = 0; i < n; i++) {
    if (mode == 0) {
      jobjectArray arr = (*env)->NewObjectArray(env, 100, clsS, NULL);
      for (int k = 0; k < 100; k++) { jobject o = newS(env, k); (*env)->SetObjectArrayElement(env, arr, k, o); (*env)->DeleteLocalRef(env, o); }
      v[0].l = arr; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeSArr, v); (*env)->DeleteLocalRef(env, arr);
    } else if (mode == 1) {
      v[0].i = 100;
      jobject list = (*env)->NewObjectA(env, clsArrayList, ctorArrayList, v);
      for (int k = 0; k < 100; k++) { jobject o = newS(env, k); v[0].l = o; (*env)->CallBooleanMethodA(env, list, mArrayListAdd, v); (*env)->DeleteLocalRef(env, o); }
      v[0].l = list; s += (*env)->CallStaticIntMethodA(env, clsT, mTakeSList, v); (*env)->DeleteLocalRef(env, list);
    } else {
      for (int k = 0; k < 100; k++) writeS(tb + 32 * k, k);
      v[0].i = 100;
      s += (*env)->CallStaticIntMethodA(env, clsT, mode == 2 ? mTakeSListBuf : mTakeSListBufNoObj, v);
    }
  }
  return s;
}
static jint JNICALL sListFromK(JNIEnv *env, jclass c, jobject list) {
  jint cnt = (*env)->CallIntMethodA(env, list, mListSize, NULL);
  int s = 0;
  for (int k = 0; k < cnt; k++) { jvalue v[1]; v[0].i = k; jobject o = (*env)->CallObjectMethodA(env, list, mListGet, v); s += sObjFromK(env, c, o); (*env)->DeleteLocalRef(env, o); }
  return s;
}
static jint JNICALL sArrFromK(JNIEnv *env, jclass c, jobjectArray arr) {
  jsize cnt = (*env)->GetArrayLength(env, arr);
  int s = 0;
  for (int k = 0; k < cnt; k++) { jobject o = (*env)->GetObjectArrayElement(env, arr, k); s += sObjFromK(env, c, o); (*env)->DeleteLocalRef(env, o); }
  return s;
}
static jint JNICALL sListBufCrit(CA jint cnt) {
  int s = 0;
  for (int k = 0; k < cnt; k++) { const SRec *r = (const SRec *)(tb + 32 * k); s += r->a + (jint)r->b + r->c + r->d + r->e + r->f + r->g + r->h + r->i + r->j; }
  return s;
}

// ======================= 6. closures Kotlin -> Rust =======================
static jlong JNICALL closureHandle(JNIEnv *e, jclass c) { return (jlong)(intptr_t)&theClosure; }
static jint JNICALL cInt(JNIEnv *e, jclass c, jlong h, jint x) { Closure *k = (Closure *)(intptr_t)h; return k->fn(k->data, x); }
static jint JNICALL cIntFast(JNIEnv *e, jclass c, jlong h, jint x) { Closure *k = (Closure *)(intptr_t)h; return k->fn(k->data, x); }
static jint JNICALL cIntCrit(CA jlong h, jint x) { Closure *k = (Closure *)(intptr_t)h; return k->fn(k->data, x); }
static jint JNICALL cIntObj(JNIEnv *e, jobject thiz, jint x) { Closure *k = (Closure *)(intptr_t)(*e)->GetLongField(e, thiz, fFnHandle); return k->fn(k->data, x); }
static jint JNICALL cIntObjFast(JNIEnv *e, jobject thiz, jint x) { Closure *k = (Closure *)(intptr_t)(*e)->GetLongField(e, thiz, fFnHandleFast); return k->fn(k->data, x); }
static jboolean JNICALL cRecCrit(CA jlong h, jint a, jlong b, jboolean c1, jboolean d, jboolean e1, jboolean f, jboolean g, jboolean hh, jint i, jint j) {
  Closure *k = (Closure *)(intptr_t)h;
  SRec r = {a, b, c1, d, e1, f, g, hh, i, j};
  return k->rec(k->data, &r);
}
static jboolean JNICALL cRecObjFast(JNIEnv *env, jclass c, jlong h, jobject o) {
  Closure *k = (Closure *)(intptr_t)h;
  SRec r;
  r.a = (*env)->GetIntField(env, o, fS[0]); r.b = (*env)->GetLongField(env, o, fS[1]);
  r.c = (*env)->GetBooleanField(env, o, fS[2]); r.d = (*env)->GetBooleanField(env, o, fS[3]); r.e = (*env)->GetBooleanField(env, o, fS[4]);
  r.f = (*env)->GetBooleanField(env, o, fS[5]); r.g = (*env)->GetBooleanField(env, o, fS[6]); r.h = (*env)->GetBooleanField(env, o, fS[7]);
  r.i = (*env)->GetIntField(env, o, fS[8]); r.j = (*env)->GetIntField(env, o, fS[9]);
  return k->rec(k->data, &r);
}
static jboolean JNICALL cRecBufCrit(CA jlong h) { Closure *k = (Closure *)(intptr_t)h; return k->rec(k->data, (const SRec *)tb); }

// ======================= 7. async =======================
static _Atomic uint32_t astate;
static _Atomic int64_t aresult;
static void JNICALL complete(CA jlong h, jint v) {
  atomic_store_explicit(&aresult, v, memory_order_relaxed);
  if (atomic_exchange(&astate, 1) == 2) fwake(&astate);
}
static void await_done(void) {
  uint32_t z = 0;
  if (atomic_compare_exchange_strong(&astate, &z, 2))
    while (atomic_load(&astate) == 2) fwait(&astate, 2);
}
static _Atomic uint32_t ping, pong, ppStop;
static int ppSpin;
static void *partner(void *arg) {
  uint32_t last = 0;
  for (;;) {
    uint32_t v;
    while ((v = atomic_load(&ping)) == last) { if (atomic_load(&ppStop)) return NULL; if (!ppSpin) fwait(&ping, last); }
    last = v;
    atomic_store(&pong, v);
    if (!ppSpin) fwake(&pong);
  }
}
static jlong JNICALL asyncLoop(JNIEnv *env, jclass c, jint n, jint mode) {
  int64_t s = 0;
  jvalue a[1];
  a[0].j = (jlong)(intptr_t)&theClosure;
  if (mode >= 7) { // native ping-pong between two native threads: one round trip = two wakes
    ppSpin = mode == 8;
    atomic_store(&ping, 0); atomic_store(&pong, 0); atomic_store(&ppStop, 0);
    pthread_t t; pthread_create(&t, NULL, partner, NULL);
    for (uint32_t i = 1; i <= (uint32_t)n; i++) {
      atomic_store(&ping, i);
      if (!ppSpin) fwake(&ping);
      uint32_t v;
      while ((v = atomic_load(&pong)) != i) if (!ppSpin) fwait(&pong, v);
    }
    atomic_store(&ppStop, 1); atomic_store(&ping, 0xFFFFFFFF); fwake(&ping);
    pthread_join(t, NULL);
    return n;
  }
  for (int i = 0; i < n; i++) {
    atomic_store(&astate, 0);
    (*env)->CallStaticVoidMethodA(env, clsAsync, mAsync[mode], a);
    if (mode == 6) { while (atomic_load(&astate) != 1) ; }
    else if (mode >= 3) await_done();
    else if (atomic_load(&astate) != 1) { fprintf(stderr, "async mode %d did not complete inline\n", mode); return -1; }
    s += atomic_load(&aresult);
  }
  return s;
}

// ======================= 8. events =======================
static void JNICALL emit(JNIEnv *e, jclass c, jlong h, jint a, jdouble b) { Closure *k = (Closure *)(intptr_t)h; k->ev(k->data, a, b); }
static void JNICALL emitFast(JNIEnv *e, jclass c, jlong h, jint a, jdouble b) { Closure *k = (Closure *)(intptr_t)h; k->ev(k->data, a, b); }
static void JNICALL emitCrit(CA jlong h, jint a, jdouble b) { Closure *k = (Closure *)(intptr_t)h; k->ev(k->data, a, b); }
static void JNICALL emitStrFast(JNIEnv *env, jclass c, jlong h, jstring s) {
  Closure *k = (Closure *)(intptr_t)h;
  char buf[64];
  jsize n = (*env)->GetStringLength(env, s);
  (*env)->GetStringUTFRegion(env, s, 0, n, buf); // ASCII payload: UTF-8 length == UTF-16 length
  k->evs(k->data, (const uint8_t *)buf, n);
}
static void JNICALL emitBufCrit(CA jlong h, jint len) { Closure *k = (Closure *)(intptr_t)h; k->evs(k->data, tb, len); }

// ======================= 9. references =======================
static int64_t refOps(JNIEnv *env, int n, int mode, jobject obj) {
  int64_t s = 0;
  jweak w = (*env)->NewWeakGlobalRef(env, obj);
  for (int i = 0; i < n; i++) {
    switch (mode) {
    case 0: { jobject g = (*env)->NewGlobalRef(env, obj); s += (intptr_t)g & 1; (*env)->DeleteGlobalRef(env, g); } break;
    case 1: { jobject l = (*env)->NewLocalRef(env, obj); s += (intptr_t)l & 1; (*env)->DeleteLocalRef(env, l); } break;
    case 2: { jweak x = (*env)->NewWeakGlobalRef(env, obj); s += (intptr_t)x & 1; (*env)->DeleteWeakGlobalRef(env, x); } break;
    case 3: { jobject l = (*env)->NewLocalRef(env, w); s += (intptr_t)l & 1; (*env)->DeleteLocalRef(env, l); } break;
    }
  }
  (*env)->DeleteWeakGlobalRef(env, w);
  return s;
}
static jlong JNICALL refLoop(JNIEnv *env, jclass c, jint n, jint mode) { return refOps(env, n, mode, adder); }
typedef struct { int n, mode; int64_t ns; } RefJob;
static _Atomic int refReady, refGo;
static void *refThread(void *arg) {
  RefJob *j = arg;
  JNIEnv *env;
  (*vm)->AttachCurrentThreadAsDaemon(vm, (void *)&env, NULL);
  jobject local = (*env)->NewLocalRef(env, adder);
  atomic_fetch_add(&refReady, 1);
  while (!atomic_load(&refGo)) ;
  int64_t t0 = now_ns();
  sink += refOps(env, j->n, j->mode, local);
  j->ns = now_ns() - t0;
  (*env)->DeleteLocalRef(env, local);
  (*vm)->DetachCurrentThread(vm);
  return NULL;
}
// Runs `mode` on `threads` native threads at once; returns the slowest thread's elapsed ns.
static jlong JNICALL refParallel(JNIEnv *env, jclass c, jint n, jint mode, jint threads) {
  pthread_t t[16]; RefJob j[16];
  atomic_store(&refReady, 0); atomic_store(&refGo, 0);
  for (int k = 0; k < threads; k++) { j[k].n = n; j[k].mode = mode; pthread_create(&t[k], NULL, refThread, &j[k]); }
  while (atomic_load(&refReady) < threads) ;
  atomic_store(&refGo, 1);
  int64_t mx = 0;
  for (int k = 0; k < threads; k++) { pthread_join(t[k], NULL); if (j[k].ns > mx) mx = j[k].ns; }
  return mx;
}

// ======================= 10. shared memory =======================
static jlong JNICALL ptrLoop(JNIEnv *env, jclass c, jint n, jint mode, jobject buf) {
  int64_t s = 0;
  if (mode == 0) { volatile int32_t *p = (volatile int32_t *)(tb + 64); for (int i = 0; i < n; i++) s += *p; }
  else if (mode == 1) { _Atomic int32_t *p = (_Atomic int32_t *)(tb + 64); for (int i = 0; i < n; i++) s += atomic_load_explicit(p, memory_order_acquire); }
  else if (mode == 2) { for (int i = 0; i < n; i++) s += (intptr_t)(*env)->GetDirectBufferAddress(env, buf) & 1; }
  else { for (int i = 0; i < n; i++) s += (*env)->GetDirectBufferCapacity(env, buf); }
  return s;
}
static jlong JNICALL tbAddress(JNIEnv *e, jclass c) { return (jlong)(intptr_t)tb; }
static void JNICALL setNm(JNIEnv *e, jclass c, jlong b, jlong i) { nm = (uint8_t *)(intptr_t)b; nmi = (int32_t *)(intptr_t)i; }
static jint JNICALL nmTake(CA jint len) { return len + nm[len - 1]; }
static jint JNICALL sNmCrit(CA0) {
  const SRec *r = (const SRec *)nmi;
  return r->a + (jint)r->b + r->c + r->d + r->e + r->f + r->g + r->h + r->i + r->j;
}
static jlong JNICALL nmiLoop(JNIEnv *env, jclass c, jint n) { int64_t s = 0; volatile int32_t *p = nmi + 16; for (int i = 0; i < n; i++) s += *p; return s; }

// ======================= init =======================
static jobject JNICALL nInit(JNIEnv *env, jclass c, jobject adderObj) {
  if (tbBuf != NULL) return tbBuf;
#define G(x) (jclass)(*env)->NewGlobalRef(env, x)
  clsT = G((*env)->FindClass(env, "floors/T"));
  clsS = G((*env)->FindClass(env, "floors/S"));
  clsM = G((*env)->FindClass(env, "floors/M"));
  clsAsync = G((*env)->FindClass(env, "floors/Async"));
  clsAdder = G((*env)->FindClass(env, "floors/Adder"));
  clsIAdder = G((*env)->FindClass(env, "floors/IAdder"));
  clsArrayList = G((*env)->FindClass(env, "java/util/ArrayList"));
  clsDouble = G((*env)->FindClass(env, "java/lang/Double"));
  clsString = G((*env)->FindClass(env, "java/lang/String"));
  clsList = G((*env)->FindClass(env, "java/util/List"));
  adder = (*env)->NewGlobalRef(env, adderObj);
#define SM(name, sig) (*env)->GetStaticMethodID(env, clsT, name, sig)
  mAdd = SM("add", "(II)I");
  mAddV = (*env)->GetMethodID(env, clsAdder, "add", "(II)I");
  mAddI = (*env)->GetMethodID(env, clsIAdder, "add", "(II)I");
  mTakeStr = SM("takeStr", "(Ljava/lang/String;)I");
  mTakeBufUtf8 = SM("takeBufUtf8", "(I)I");
  mTakeBufLatin1 = SM("takeBufLatin1", "(I)I");
  mTakeBytesUtf8 = SM("takeBytesUtf8", "([B)I");
  mTakeBytes = SM("takeBytes", "([B)I");
  mTakeDbb = SM("takeDbb", "(Ljava/nio/ByteBuffer;)I");
  mTakeTb = SM("takeTb", "(I)I");
  mTakeS = SM("takeS", "(Lfloors/S;)I");
  mTakeSFlat = SM("takeSFlat", "(IJZZZZZZII)I");
  mTakeSFlatBuild = SM("takeSFlatBuild", "(IJZZZZZZII)I");
  mTakeSBuf = SM("takeSBuf", "()I");
  mTakeSBufBuild = SM("takeSBufBuild", "()I");
  mTakeM = SM("takeM", "(Lfloors/M;)I");
  mTakeMFlat = SM("takeMFlat", "(Ljava/lang/String;[Ljava/lang/String;ZZD)I");
  mTakeMBuf = SM("takeMBuf", "(I)I");
  mTakeSArr = SM("takeSArr", "([Lfloors/S;)I");
  mTakeSList = SM("takeSList", "(Ljava/util/List;)I");
  mTakeSListBuf = SM("takeSListBuf", "(I)I");
  mTakeSListBufNoObj = SM("takeSListBufNoObj", "(I)I");
  mTakeNmUtf8 = SM("takeNmUtf8", "(I)I");
  mTakeNmLatin1 = SM("takeNmLatin1", "(I)I");
  mTakeMNm = SM("takeMNm", "(I)I");
  ctorS = (*env)->GetMethodID(env, clsS, "<init>", "(IJZZZZZZII)V");
  ctorM = (*env)->GetMethodID(env, clsM, "<init>", "(Ljava/lang/String;Ljava/util/List;ZLjava/lang/Double;)V");
  ctorArrayList = (*env)->GetMethodID(env, clsArrayList, "<init>", "(I)V");
  mArrayListAdd = (*env)->GetMethodID(env, clsArrayList, "add", "(Ljava/lang/Object;)Z");
  mDoubleValueOf = (*env)->GetStaticMethodID(env, clsDouble, "valueOf", "(D)Ljava/lang/Double;");
  mListSize = (*env)->GetMethodID(env, clsList, "size", "()I");
  mListGet = (*env)->GetMethodID(env, clsList, "get", "(I)Ljava/lang/Object;");
  const char *an[8] = {"start0", "start1", "start2", "start3", "start4", "start5", "start5", NULL};
  for (int k = 0; k < 7; k++) mAsync[k] = (*env)->GetStaticMethodID(env, clsAsync, an[k], "(J)V");
  const char *fn[10] = {"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"};
  const char *fsig[10] = {"I", "J", "Z", "Z", "Z", "Z", "Z", "Z", "I", "I"};
  for (int k = 0; k < 10; k++) fS[k] = (*env)->GetFieldID(env, clsS, fn[k], fsig[k]);
  fMname = (*env)->GetFieldID(env, clsM, "name", "Ljava/lang/String;");
  fMtags = (*env)->GetFieldID(env, clsM, "tags", "Ljava/util/List;");
  fMflag = (*env)->GetFieldID(env, clsM, "flag", "Z");
  fMscore = (*env)->GetFieldID(env, clsM, "score", "Ljava/lang/Double;");
  fDoubleValue = (*env)->GetFieldID(env, clsDouble, "value", "D");
  jclass cf = (*env)->FindClass(env, "floors/RustIntFnObj");
  fFnHandle = (*env)->GetFieldID(env, cf, "handle", "J");
  jclass cff = (*env)->FindClass(env, "floors/RustIntFnObjFast");
  fFnHandleFast = (*env)->GetFieldID(env, cff, "handle", "J");
  if ((*env)->ExceptionCheck(env)) return NULL;
  make_strings();
  void *p_tb = NULL, *p_sc = NULL;
  if (posix_memalign(&p_tb, 64, 1 << 20) != 0 || posix_memalign(&p_sc, 64, 1 << 20) != 0) return NULL;
  tb = (uint8_t *)p_tb;
  memset(tb, 0, 1 << 20);
  scratch = (uint8_t *)p_sc;
  for (int i = 0; i < (1 << 20); i++) scratch[i] = (uint8_t)i;
  tbBuf = (*env)->NewGlobalRef(env, (*env)->NewDirectByteBuffer(env, tb, 1 << 20));
  return tbBuf;
}

#define F(name, sig, fn) {name, sig, (void *)fn}
static JNINativeMethod nMethods[] = {
    F("init", "(Lfloors/Adder;)Ljava/nio/ByteBuffer;", nInit),
    F("loopCall", "(II)J", loopCall),
    F("add", "(II)I", nAdd), F("addFast", "(II)I", nAddFast), F("addCrit", "(II)I", nAddCrit),
    F("strToK", "(III)J", strToK),
    F("sUtfChars", "(Ljava/lang/String;)I", sUtfChars), F("sCritical", "(Ljava/lang/String;)I", sCritical),
    F("sChars", "(Ljava/lang/String;)I", sChars), F("sRegion", "(Ljava/lang/String;)I", sRegion),
    F("sUtfRegion", "(Ljava/lang/String;)I", sUtfRegion),
    F("bytesToK", "(III)J", bytesToK),
    F("bRegion", "([B)I", bRegion), F("bCritical", "([B)I", bCritical), F("bElements", "([B)I", bElements),
    F("dbbAddr", "(Ljava/nio/ByteBuffer;)I", dbbAddr), F("tbTake", "(I)I", tbTake),
    F("sToK", "(II)J", sToK), F("sObjFromK", "(Lfloors/S;)I", sObjFromK),
    F("sFlat", "(IJZZZZZZII)I", sFlat), F("sFlatFast", "(IJZZZZZZII)I", sFlatFast), F("sFlatCrit", "(IJZZZZZZII)I", sFlatCrit),
    F("sBufCrit", "()I", sBufCrit),
    F("mToK", "(II)J", mToK), F("mObjFromK", "(Lfloors/M;)I", mObjFromK),
    F("mFlatFromK", "(Ljava/lang/String;[Ljava/lang/String;ZZD)I", mFlatFromK), F("mBufCrit", "(I)I", mBufCrit),
    F("sListToK", "(II)J", sListToK), F("sListFromK", "(Ljava/util/List;)I", sListFromK),
    F("sArrFromK", "([Lfloors/S;)I", sArrFromK), F("sListBufCrit", "(I)I", sListBufCrit),
    F("closureHandle", "()J", closureHandle), F("cInt", "(JI)I", cInt), F("cIntFast", "(JI)I", cIntFast),
    F("cIntCrit", "(JI)I", cIntCrit), F("cRecCrit", "(JIJZZZZZZII)Z", cRecCrit),
    F("cRecObjFast", "(JLfloors/S;)Z", cRecObjFast), F("cRecBufCrit", "(J)Z", cRecBufCrit),
    F("complete", "(JI)V", complete), F("asyncLoop", "(II)J", asyncLoop),
    F("emit", "(JID)V", emit), F("emitFast", "(JID)V", emitFast), F("emitCrit", "(JID)V", emitCrit),
    F("emitStrFast", "(JLjava/lang/String;)V", emitStrFast), F("emitBufCrit", "(JI)V", emitBufCrit),
    F("refLoop", "(II)J", refLoop), F("refParallel", "(III)J", refParallel),
    F("ptrLoop", "(IILjava/nio/ByteBuffer;)J", ptrLoop), F("tbAddress", "()J", tbAddress),
    F("setNm", "(JJ)V", setNm), F("nmTake", "(I)I", nmTake), F("sNmCrit", "()I", sNmCrit), F("nmiLoop", "(I)J", nmiLoop),
};

JNIEXPORT jint JNI_OnLoad(JavaVM *v, void *reserved) {
  vm = v;
  JNIEnv *env;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return -1;
  jclass n = (*env)->FindClass(env, "floors/N");
  if ((*env)->RegisterNatives(env, n, nMethods, sizeof nMethods / sizeof nMethods[0]) != 0) return -1;
  JNINativeMethod o[] = {F("invoke", "(I)I", cIntObj)};
  if ((*env)->RegisterNatives(env, (*env)->FindClass(env, "floors/RustIntFnObj"), o, 1) != 0) return -1;
  JNINativeMethod of[] = {F("invoke", "(I)I", cIntObjFast)};
  if ((*env)->RegisterNatives(env, (*env)->FindClass(env, "floors/RustIntFnObjFast"), of, 1) != 0) return -1;
  clsN = (jclass)(*env)->NewGlobalRef(env, n);
  return JNI_VERSION_1_6;
}
