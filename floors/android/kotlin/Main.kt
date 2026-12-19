package floors

import java.lang.management.ManagementFactory
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.CharBuffer

val isArt = System.getProperty("java.vm.name")?.contains("Dalvik") == true

/** One benchmark: [body] runs n operations and returns a checksum, or (timed) the elapsed ns it measured itself. */
class B(val group: String, val op: String, val mech: String, val caseId: String, val timed: Boolean = false, val body: (Int) -> Long)

object HsAlloc {
  private val mx = ManagementFactory.getThreadMXBean() as com.sun.management.ThreadMXBean
  fun bytes(): Long = mx.getThreadAllocatedBytes(Thread.currentThread().id)
}

object ArtAlloc {
  private val dbg = Class.forName("android.os.Debug")
  private val startM = dbg.getMethod("startAllocCounting")
  private val stopM = dbg.getMethod("stopAllocCounting")
  private val resetM = dbg.getMethod("resetThreadAllocSize")
  private val sizeM = dbg.getMethod("getThreadAllocSize")
  fun start() { resetM.invoke(null); startM.invoke(null); resetM.invoke(null) }
  fun stop(): Long { val b = (sizeM.invoke(null) as Int).toLong(); stopM.invoke(null); return b }
}

@Volatile var blackhole = 0L
var targetRoundNs = 10_000_000L
var warmupNs = 400_000_000L
var rounds = 15

fun timeRound(b: B, n: Int): Long {
  if (b.timed) return b.body(n)
  val t0 = System.nanoTime()
  blackhole += b.body(n)
  return System.nanoTime() - t0
}

fun measure(b: B): String {
  var n = 64
  var first = -1.0
  while (true) {
    val t = timeRound(b, n)
    if (first < 0) first = t.toDouble() / n
    if (t >= targetRoundNs || n >= (1 shl 27)) break
    n = if (t <= 0) n * 8 else minOf(1 shl 27, maxOf(n * 2, (n.toDouble() * targetRoundNs / t * 1.1).toLong().toInt()))
  }
  val w0 = System.nanoTime()
  var w = 0
  while (w < 15 || System.nanoTime() - w0 < warmupNs) { timeRound(b, n); w++ }
  val r = DoubleArray(rounds) { timeRound(b, n).toDouble() / n }
  r.sort()
  val spread = r[rounds - 1] - r[0]
  // allocation pass (separate: ART's counting instruments allocation)
  val alloc: Double = try {
    if (isArt) { ArtAlloc.start(); timeRound(b, n); ArtAlloc.stop().toDouble() / n }
    else { val a0 = HsAlloc.bytes(); timeRound(b, n); (HsAlloc.bytes() - a0).toDouble() / n }
  } catch (t: Throwable) { Double.NaN }
  return "R\t${b.group}\t${b.op}\t${b.mech}\t${"%.2f".format(r[0])}\t${"%.2f".format(r[rounds / 2])}\t${"%.1f".format(alloc)}\t${"%.1f".format(first)}\t$n\t${b.caseId}\t${"%.2f".format(spread)}"
}

fun cyr(n: Int): String = buildString { for (i in 0 until n) append((0x430 + i % 32).toChar()) }
val STR = arrayOf("abcdefghijklmnop", cyr(16), buildString { for (i in 0 until 1024) append('a' + i % 26) }, cyr(512))
val STRN = arrayOf("ascii 16 B", "non-ASCII 16 chars (32 B)", "ASCII 1 KiB", "non-ASCII 1 KiB (512 chars)")

/** ART: VMRuntime.newNonMovableArray + addressOf (hidden API; not enforced under app_process). */
fun pinArrays(): Boolean = try {
  val c = Class.forName("dalvik.system.VMRuntime")
  val rt = c.getMethod("getRuntime").invoke(null)
  val nma = c.getMethod("newNonMovableArray", Class::class.java, Int::class.javaPrimitiveType)
  val addr = c.getMethod("addressOf", Any::class.java)
  T.NM = nma.invoke(rt, java.lang.Byte.TYPE, 1 shl 20) as ByteArray
  T.NMI = nma.invoke(rt, Integer.TYPE, 4096) as IntArray
  setNm(addr.invoke(rt, T.NM) as Long, addr.invoke(rt, T.NMI) as Long)
  true
} catch (t: Throwable) { if (isArt) println("# pinned arrays unavailable: $t"); false }
var nm = false

fun benches(): List<B> {
  val plat = System.getProperty("floors.platform") ?: if (isArt) "quest" else "hotspot"
  val tb = T.TB
  val h = closureHandle()
  val l = ArrayList<B>()
  fun bench(g: String, op: String, mech: String, caseId: String = "", timed: Boolean = false, body: (Int) -> Long) {
    l.add(B(g, op, mech, caseId, timed, body))
  }

  // 1. Rust -> Kotlin sync call (Int, Int) -> Int; loops run in native code.
  val m1 = listOf(
    "CallStaticIntMethodA, env passed in" to "call.sync-add@$plat/static-a",
    "CallStaticIntMethod (varargs)" to "call.sync-add@$plat/static-varargs",
    "CallIntMethodA virtual (final class)" to "call.sync-add@$plat/virtual-final",
    "CallNonvirtualIntMethodA" to "call.sync-add@$plat/nonvirtual",
    "CallIntMethodA via interface method id" to "call.sync-add@$plat/interface",
    "static + GetEnv per call" to "call.sync-add@$plat/static-getenv",
    "static + AttachCurrentThreadAsDaemon per call" to "call.sync-add@$plat/static-attach-daemon",
    "static + AttachCurrentThread per call" to "call.sync-add@$plat/static-attach",
    "static + env from C __thread" to "call.sync-add@$plat/static-tls-env",
    "GetEnv alone" to "load.module-lookup@$plat/getenv",
    "AttachCurrentThreadAsDaemon alone (attached thread)" to "load.module-lookup@$plat/attach-daemon",
    "AttachCurrentThread alone (attached thread)" to "load.module-lookup@$plat/attach",
    "__thread env read alone" to "load.module-lookup@$plat/tls-env",
  )
  for ((mode, pair) in m1.withIndex()) bench("1", "R->K add(Int,Int)", pair.first, pair.second) { n -> loopCall(n, mode) }

  // 2. Kotlin -> Rust call
  bench("2", "K->R add(Int,Int)", "external fun", "call.platform-to-rust-add@$plat/external") { n -> var s = 0L; for (i in 0 until n) s += add(i, 1); s }
  bench("2", "K->R add(Int,Int)", "@FastNative", "call.platform-to-rust-add@$plat/fast-native") { n -> var s = 0L; for (i in 0 until n) s += addFast(i, 1); s }
  bench("2", "K->R add(Int,Int)", "@CriticalNative", "call.platform-to-rust-add@$plat/critical-native") { n -> var s = 0L; for (i in 0 until n) s += addCrit(i, 1); s }

  // 3. strings
  val strKeys = arrayOf("ascii-16", "nonascii-16", "ascii-1k", "nonascii-1k")
  val m3 = listOf(
    "NewStringUTF + call" to "new-string-utf",
    "NewString (UTF-16, transcoded in native) + call" to "new-string-utf16",
    "memcpy to direct buffer + Kotlin String(bytes,UTF_8)" to "direct-buf-utf8",
    "memcpy to direct buffer + Kotlin String(bytes,ISO_8859_1)" to "direct-buf-latin1",
    "NewByteArray+SetByteArrayRegion + Kotlin String(bytes,UTF_8)" to "byte-array-utf8",
    "NewStringUTF alone (no call)" to "new-string-utf-alone",
    "NewString alone (no call)" to "new-string-utf16-alone",
  )
  for (w in 0..3) for ((mode, pair) in m3.withIndex()) {
    if (mode == 3 && (w == 1 || w == 3)) continue
    bench("3a", "R->K string ${STRN[w]}", pair.first, "string.r-to-k-${strKeys[w]}@$plat/${pair.second}") { n -> strToK(n, w, mode) }
  }
  if (nm) for (w in 0..3) {
    bench("3a", "R->K string ${STRN[w]}", "memcpy into pinned byte[] + Kotlin String(bytes,UTF_8) [ART hidden API]", "string.r-to-k-${strKeys[w]}@$plat/pinned-array-utf8") { n -> strToK(n, w, 7) }
    if (w == 0 || w == 2) bench("3a", "R->K string ${STRN[w]}", "memcpy into pinned byte[] + Kotlin String(bytes,ISO_8859_1) [ART hidden API]", "string.r-to-k-${strKeys[w]}@$plat/pinned-array-latin1") { n -> strToK(n, w, 8) }
  }
  val enc = Charsets.UTF_8.newEncoder()
  for (w in 0..3) {
    val s = STR[w]
    val k = strKeys[w]
    val op = "K->R string ${STRN[w]}"
    bench("3b", op, "GetStringUTFChars+Release (FastNative)", "string.k-to-r-$k@$plat/get-string-utf-chars") { n -> var x = 0L; for (i in 0 until n) x += sUtfChars(s); x }
    bench("3b", op, "GetStringCritical + native UTF-16->8 (FastNative)", "string.k-to-r-$k@$plat/get-string-critical") { n -> var x = 0L; for (i in 0 until n) x += sCritical(s); x }
    bench("3b", op, "GetStringChars + native UTF-16->8 (FastNative)", "string.k-to-r-$k@$plat/get-string-chars") { n -> var x = 0L; for (i in 0 until n) x += sChars(s); x }
    bench("3b", op, "GetStringRegion + native UTF-16->8 (FastNative)", "string.k-to-r-$k@$plat/get-string-region") { n -> var x = 0L; for (i in 0 until n) x += sRegion(s); x }
    bench("3b", op, "GetStringUTFLength+GetStringUTFRegion (FastNative)", "string.k-to-r-$k@$plat/get-string-utf-region") { n -> var x = 0L; for (i in 0 until n) x += sUtfRegion(s); x }
    bench("3b", op, "encodeToByteArray + GetByteArrayRegion (FastNative)", "string.k-to-r-$k@$plat/encode-byte-array-region") { n -> var x = 0L; for (i in 0 until n) x += bRegion(s.encodeToByteArray()); x }
    bench("3b", op, "encodeToByteArray + GetPrimitiveArrayCritical (FastNative)", "string.k-to-r-$k@$plat/encode-byte-array-critical") { n -> var x = 0L; for (i in 0 until n) x += bCritical(s.encodeToByteArray()); x }
    bench("3b", op, "encodeToByteArray + put into direct buffer + CriticalNative", "string.k-to-r-$k@$plat/encode-direct-buf-critical") { n ->
      var x = 0L; for (i in 0 until n) { val b = s.encodeToByteArray(); tb.position(0); tb.put(b); x += tbTake(b.size) }; x }
    bench("3b", op, "Kotlin UTF-8 loop, absolute puts into direct buffer + CriticalNative", "string.k-to-r-$k@$plat/kotlin-utf8-direct-buf-critical") { n ->
      var x = 0L; for (i in 0 until n) x += tbTake(encodeInto(s, tb, 0)); x }
    bench("3b", op, "Kotlin UTF-8 loop into ByteArray + bulk put + CriticalNative", "string.k-to-r-$k@$plat/kotlin-utf8-array-bulk-critical") { n ->
      val a = T.scratch; var x = 0L; for (i in 0 until n) { val m = encodeInto(s, a, 0); tb.position(0); tb.put(a, 0, m); x += tbTake(m) }; x }
    bench("3b", op, "reused CharsetEncoder into direct buffer + CriticalNative", "string.k-to-r-$k@$plat/charset-encoder-direct-buf-critical") { n ->
      var x = 0L; for (i in 0 until n) { enc.reset(); tb.clear(); tb.limit(3 * s.length + 8); enc.encode(CharBuffer.wrap(s), tb, true); x += tbTake(tb.position()) }; tb.clear(); x }
  }

  if (nm) for (w in 0..3) {
    val s = STR[w]
    bench("3b", "K->R string ${STRN[w]}", "Kotlin UTF-8 loop into pinned byte[] + CriticalNative [ART hidden API]", "string.k-to-r-${strKeys[w]}@$plat/kotlin-utf8-pinned-array-critical") { n ->
      val a = T.NM; var x = 0L; for (i in 0 until n) x += nmTake(encodeInto(s, a, 0)); x }
  }

  // 4. bytes
  for (size in intArrayOf(1024, 65536)) {
    val sz = if (size == 1024) "1k" else "64k"
    val op = "bytes ${size / 1024} KiB"
    bench("4", "R->K $op", "NewByteArray+SetByteArrayRegion + call", "bytes.r-to-k-$sz@$plat/byte-array-region") { n -> bytesToK(n, size, 0) }
    bench("4", "R->K $op", "NewDirectByteBuffer (zero-copy) + call", "bytes.r-to-k-$sz@$plat/new-direct-byte-buffer") { n -> bytesToK(n, size, 1) }
    bench("4", "R->K $op", "memcpy into existing direct buffer + call", "bytes.r-to-k-$sz@$plat/shared-direct-buf") { n -> bytesToK(n, size, 2) }
    val arr = ByteArray(size) { it.toByte() }
    val dbb = ByteBuffer.allocateDirect(size)
    bench("4", "K->R $op", "GetByteArrayRegion copy (FastNative)", "bytes.k-to-r-$sz@$plat/get-byte-array-region") { n -> var x = 0L; for (i in 0 until n) x += bRegion(arr); x }
    bench("4", "K->R $op", "Get/ReleasePrimitiveArrayCritical (FastNative)", "bytes.k-to-r-$sz@$plat/get-primitive-array-critical") { n -> var x = 0L; for (i in 0 until n) x += bCritical(arr); x }
    bench("4", "K->R $op", "Get/ReleaseByteArrayElements (FastNative)", "bytes.k-to-r-$sz@$plat/get-byte-array-elements") { n -> var x = 0L; for (i in 0 until n) x += bElements(arr); x }
    bench("4", "K->R $op", "direct ByteBuffer, GetDirectBufferAddress+Capacity per call (FastNative)", "bytes.k-to-r-$sz@$plat/direct-buf-addr-cap") { n -> var x = 0L; for (i in 0 until n) x += dbbAddr(dbb); x }
    bench("4", "K->R $op", "bytes already in shared direct buffer, CriticalNative(len)", "bytes.k-to-r-$sz@$plat/shared-direct-buf-critical") { n -> var x = 0L; for (i in 0 until n) x += tbTake(size); x }
    bench("4", "K->R $op", "ByteArray bulk put into shared direct buffer + CriticalNative", "bytes.k-to-r-$sz@$plat/array-put-direct-buf-critical") { n ->
      var x = 0L; for (i in 0 until n) { tb.position(0); tb.put(arr); x += tbTake(size) }; x }
  }

  // 5. records
  val ss = Array(16) { k -> S(k, k.toLong() shl 20, true, false, true, false, true, k and 1 == 1, 7, k + 3) }
  val sm = listOf(
    "NewObjectA (cached ctor) + call, Kotlin reads fields" to "new-object",
    "flattened JNI args, no object" to "flattened-args",
    "flattened JNI args + Kotlin constructs S" to "flattened-args-build",
    "direct buffer, Kotlin reads fields (no object)" to "direct-buf",
    "direct buffer + Kotlin constructs S" to "direct-buf-build",
  )
  for ((mode, pair) in sm.withIndex()) bench("5", "R->K scalar record", pair.first, "record.scalar-r-to-k@$plat/${pair.second}") { n -> sToK(n, mode) }
  bench("5", "K->R scalar record", "object, 10x Get<T>Field cached ids (FastNative)", "record.scalar-k-to-r@$plat/object-get-fields") { n -> var x = 0L; for (i in 0 until n) x += sObjFromK(ss[i and 15]); x }
  bench("5", "K->R scalar record", "flattened args, external fun", "record.scalar-k-to-r@$plat/flattened-external") { n -> var x = 0L; for (i in 0 until n) { val s = ss[i and 15]; x += sFlat(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j) }; x }
  bench("5", "K->R scalar record", "flattened args, @FastNative", "record.scalar-k-to-r@$plat/flattened-fast-native") { n -> var x = 0L; for (i in 0 until n) { val s = ss[i and 15]; x += sFlatFast(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j) }; x }
  bench("5", "K->R scalar record", "flattened args, @CriticalNative", "record.scalar-k-to-r@$plat/flattened-critical-native") { n -> var x = 0L; for (i in 0 until n) { val s = ss[i and 15]; x += sFlatCrit(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j) }; x }
  bench("5", "K->R scalar record", "Kotlin writes direct buffer + @CriticalNative", "record.scalar-k-to-r@$plat/direct-buf-critical") { n -> var x = 0L; for (i in 0 until n) { writeS(tb, 0, ss[i and 15]); x += sBufCrit() }; x }

  if (nm) bench("5", "K->R scalar record", "Kotlin writes pinned int[] + @CriticalNative [ART hidden API]", "record.scalar-k-to-r@$plat/pinned-int-array-critical") { n ->
    val a = T.NMI; var x = 0L
    for (i in 0 until n) {
      val s = ss[i and 15]
      a[0] = s.a; a[2] = s.b.toInt(); a[3] = (s.b shr 32).toInt()
      a[4] = (if (s.c) 1 else 0) or (if (s.d) 0x100 else 0) or (if (s.e) 0x10000 else 0) or (if (s.f) 0x1000000 else 0)
      a[5] = (if (s.g) 1 else 0) or (if (s.h) 0x100 else 0); a[6] = s.i; a[7] = s.j
      x += sNmCrit()
    }
    x
  }
  val mm = listOf(
    "objects: NewStringUTF x4, ArrayList, Double.valueOf, NewObjectA" to "objects",
    "flattened: jstring + String[] + prims, Kotlin builds M" to "flattened-args",
    "direct buffer (len-prefixed UTF-8), Kotlin decodes M" to "direct-buf",
  )
  for ((mode, pair) in mm.withIndex()) bench("5", "R->K mixed record", pair.first, "record.mixed-r-to-k@$plat/${pair.second}") { n -> mToK(n, mode) }
  if (nm) bench("5", "R->K mixed record", "pinned byte[] (len-prefixed UTF-8), Kotlin decodes M [ART hidden API]", "record.mixed-r-to-k@$plat/pinned-byte-array") { n -> mToK(n, 3) }
  val ms = Array(16) { k -> M("abcdefghijklmnop", listOf("tag-one!", "tag-two!", "tag-3333"), true, 2.5 + k) }
  bench("5", "K->R mixed record", "object: GetObjectField, List.size/get, UTF region (FastNative)", "record.mixed-k-to-r@$plat/object-get-fields") { n -> var x = 0L; for (i in 0 until n) x += mObjFromK(ms[i and 15]); x }
  bench("5", "K->R mixed record", "flattened: tags.toTypedArray() + jstrings (FastNative)", "record.mixed-k-to-r@$plat/flattened-args") { n ->
    var x = 0L; for (i in 0 until n) { val m = ms[i and 15]; val sc = m.score; x += mFlatFromK(m.name, m.tags.toTypedArray(), m.flag, sc != null, sc ?: 0.0) }; x }
  bench("5", "K->R mixed record", "Kotlin encodes into direct buffer + @CriticalNative", "record.mixed-k-to-r@$plat/direct-buf-critical") { n ->
    var x = 0L
    for (i in 0 until n) {
      val m = ms[i and 15]
      var p = 0
      val ln = encodeInto(m.name, tb, p + 4); tb.putInt(p, ln); p += 4 + ln
      tb.putInt(p, m.tags.size); p += 4
      for (t in m.tags) { val lt = encodeInto(t, tb, p + 4); tb.putInt(p, lt); p += 4 + lt }
      tb.put(p++, if (m.flag) 1 else 0)
      val sc = m.score
      tb.put(p++, if (sc != null) 1 else 0)
      if (sc != null) { tb.putDouble(p, sc); p += 8 }
      x += mBufCrit(p)
    }
    x
  }
  val lm = listOf(
    "NewObjectArray + 100x NewObjectA/SetObjectArrayElement, Kotlin asList" to "r-to-k-object-array",
    "ArrayList + 100x NewObjectA/add" to "r-to-k-array-list",
    "direct buffer, Kotlin builds List<S> (100 objects)" to "r-to-k-direct-buf-build",
    "direct buffer, Kotlin reads fields (no objects)" to "r-to-k-direct-buf-no-obj",
  )
  for ((mode, pair) in lm.withIndex()) bench("5", "R->K list of 100 scalar records", pair.first, "record.list-100@$plat/${pair.second}") { n -> sListToK(n, mode) }
  val list100 = ArrayList<S>(100).apply { for (k in 0 until 100) add(S(k, k.toLong() shl 20, true, false, true, false, true, k and 1 == 1, 7, k + 3)) }
  val arr100 = list100.toTypedArray()
  bench("5", "K->R list of 100 scalar records", "List: size/get + 10x Get<T>Field each (FastNative)", "record.list-100@$plat/k-to-r-list-get-fields") { n -> var x = 0L; for (i in 0 until n) x += sListFromK(list100); x }
  bench("5", "K->R list of 100 scalar records", "Array<S>: GetObjectArrayElement + fields (FastNative)", "record.list-100@$plat/k-to-r-array-get-fields") { n -> var x = 0L; for (i in 0 until n) x += sArrFromK(arr100); x }
  bench("5", "K->R list of 100 scalar records", "Kotlin writes 100x32 B into direct buffer + @CriticalNative", "record.list-100@$plat/k-to-r-direct-buf-critical") { n ->
    var x = 0L; for (i in 0 until n) { for (k in 0 until 100) writeS(tb, 32 * k, list100[k]); x += sListBufCrit(100) }; x }

  // 6. closures Kotlin -> Rust
  bench("6", "K->R closure (Int)->Int", "static external fun(handle, x)", "closure.int-to-int@$plat/static-external") { n -> var x = 0L; for (i in 0 until n) x += cInt(h, i); x }
  bench("6", "K->R closure (Int)->Int", "static @FastNative(handle, x)", "closure.int-to-int@$plat/static-fast-native") { n -> var x = 0L; for (i in 0 until n) x += cIntFast(h, i); x }
  bench("6", "K->R closure (Int)->Int", "static @CriticalNative(handle, x)", "closure.int-to-int@$plat/static-critical-native") { n -> var x = 0L; for (i in 0 until n) x += cIntCrit(h, i); x }
  val f1: IntFn = RustIntFn(h); val f2: IntFn = RustIntFnPlain(h); val f3: IntFn = RustIntFnObj(h); val f4: IntFn = RustIntFnObjFast(h)
  bench("6", "K->R closure (Int)->Int", "fun interface -> @CriticalNative(handle, x)", "closure.int-to-int@$plat/fun-interface-critical") { n -> var x = 0L; for (i in 0 until n) x += f1.invoke(i); x }
  bench("6", "K->R closure (Int)->Int", "fun interface -> external fun(handle, x)", "closure.int-to-int@$plat/fun-interface-external") { n -> var x = 0L; for (i in 0 until n) x += f2.invoke(i); x }
  bench("6", "K->R closure (Int)->Int", "pass object: instance external, GetLongField(handle)", "closure.int-to-int@$plat/instance-external") { n -> var x = 0L; for (i in 0 until n) x += f3.invoke(i); x }
  bench("6", "K->R closure (Int)->Int", "pass object: instance @FastNative, GetLongField(handle)", "closure.int-to-int@$plat/instance-fast-native") { n -> var x = 0L; for (i in 0 until n) x += f4.invoke(i); x }
  val g: (Int) -> Int = { v -> cIntCrit(h, v) }
  bench("6", "K->R closure (Int)->Int", "boxed Function1<Int,Int> -> @CriticalNative (ref)", "closure.int-to-int@$plat/boxed-lambda-critical") { n -> var x = 0L; for (i in 0 until n) x += g(i + 1000); x }
  val r1: RecFn = RecCrit(h); val r2: RecFn = RecObjFast(h); val r3: RecFn = RecBuf(h)
  bench("6", "K->R closure (S)->Boolean", "fun interface -> @CriticalNative(handle, 10 prims)", "closure.record-arg@$plat/fun-interface-critical-prims") { n -> var x = 0L; for (i in 0 until n) if (r1.invoke(ss[i and 15])) x++; x }
  bench("6", "K->R closure (S)->Boolean", "fun interface -> @FastNative(handle, S), 10x Get<T>Field", "closure.record-arg@$plat/fun-interface-fast-object") { n -> var x = 0L; for (i in 0 until n) if (r2.invoke(ss[i and 15])) x++; x }
  bench("6", "K->R closure (S)->Boolean", "fun interface -> write direct buffer + @CriticalNative(handle)", "closure.record-arg@$plat/fun-interface-direct-buf-critical") { n -> var x = 0L; for (i in 0 until n) if (r3.invoke(ss[i and 15])) x++; x }

  // 7. async
  val am = listOf(
    "plain callback, no coroutine (sync floor)" to "async.no-suspend@$plat/plain-callback",
    "stdlib startCoroutine, completes without suspending" to "async.no-suspend@$plat/stdlib-start-coroutine",
    "kotlinx launch(Dispatchers.Unconfined), no suspension" to "async.no-suspend@$plat/kotlinx-unconfined",
    "stdlib coroutine suspends, resumed by parked Kotlin thread; Rust futex-waits" to "async.suspend@$plat/stdlib-parked-futex",
    "kotlinx launch(Dispatchers.Default); Rust futex-waits" to "async.suspend@$plat/kotlinx-default-futex",
    "no coroutine: unpark Kotlin worker, it calls back; Rust futex-waits" to "async.suspend@$plat/worker-park-futex",
    "no coroutine: unpark Kotlin worker; Rust spins" to "async.suspend@$plat/worker-park-spin",
    "native-only ping-pong round trip, futex (2 wakes)" to "async.wake@$plat/native-pingpong-futex",
    "native-only ping-pong round trip, spinning" to "async.wake@$plat/native-pingpong-spin",
  )
  for ((mode, pair) in am.withIndex()) bench("7", "async start + await", pair.first, pair.second) { n -> asyncLoop(n, mode) }

  // 8. events
  bench("8", "event K->R (Int, Double)", "external fun(handle, a, b)", "event.scalar@$plat/external") { n -> for (i in 0 until n) emit(h, i, 0.5); 0L }
  bench("8", "event K->R (Int, Double)", "@FastNative(handle, a, b)", "event.scalar@$plat/fast-native") { n -> for (i in 0 until n) emitFast(h, i, 0.5); 0L }
  bench("8", "event K->R (Int, Double)", "@CriticalNative(handle, a, b)", "event.scalar@$plat/critical-native") { n -> for (i in 0 until n) emitCrit(h, i, 0.5); 0L }
  bench("8", "event K->R (Int, Double)", "putInt/putDouble into direct buffer + @CriticalNative(handle, len)", "event.scalar@$plat/direct-buf-critical") { n ->
    for (i in 0 until n) { tb.putInt(0, i); tb.putDouble(4, 0.5); emitBufCrit(h, 12) }; 0L }
  bench("8", "event K->R 16 B ASCII string", "@FastNative(handle, String), GetStringUTFRegion", "event.string@$plat/fast-native-utf-region") { n -> for (i in 0 until n) emitStrFast(h, STR[0]); 0L }
  bench("8", "event K->R 16 B ASCII string", "Kotlin UTF-8 loop into direct buffer + @CriticalNative", "event.string@$plat/direct-buf-critical") { n -> for (i in 0 until n) emitBufCrit(h, encodeInto(STR[0], tb, 0)); 0L }

  // 9. references (SharedRef)
  val rm = listOf(
    "NewGlobalRef + DeleteGlobalRef" to "global-ref",
    "NewLocalRef + DeleteLocalRef" to "local-ref",
    "NewWeakGlobalRef + DeleteWeakGlobalRef" to "weak-global-ref",
    "NewLocalRef(weak) + DeleteLocalRef (upgrade)" to "weak-upgrade-local",
  )
  for ((mode, pair) in rm.withIndex()) bench("9", "ref pair, 1 thread", pair.first, "object.clone-drop@$plat/${pair.second}") { n -> refLoop(n, mode) }
  for ((mode, pair) in rm.withIndex()) bench("9", "ref pair, 4 threads at once (per-thread ns/op)", pair.first, "object.clone-drop-4t@$plat/${pair.second}", timed = true) { n -> refParallel(n, mode, 4) }

  // 10. shared memory
  val addr = tbAddress()
  bench("10", "Kotlin int field", "ByteBuffer putInt+getInt absolute (native order)", "buffer.field-platform@$plat/byte-buffer-put-get") { n -> var x = 0L; for (i in 0 until n) { val o = 64 + ((i and 15) shl 2); tb.putInt(o, i); x += tb.getInt(o) }; x }
  bench("10", "Kotlin int field", "ByteBuffer getInt absolute", "buffer.field-platform@$plat/byte-buffer-get") { n -> var x = 0L; for (i in 0 until n) x += tb.getInt(64 + ((i and 15) shl 2)); x }
  bench("10", "Kotlin int field", "ByteBuffer putInt absolute", "buffer.field-platform@$plat/byte-buffer-put") { n -> for (i in 0 until n) tb.putInt(64 + ((i and 15) shl 2), i); 0L }
  if (Mem.hasVh() && (!isArt || System.getProperty("floors.vh") != null)) {
    bench("10", "Kotlin int field", "VarHandle (byteBufferView) set+get", "buffer.field-platform@$plat/varhandle-set-get") { n -> var x = 0L; for (i in 0 until n) { val o = 64 + ((i and 15) shl 2); Mem.vhSet(tb, o, i); x += Mem.vhGet(tb, o) }; x }
    bench("10", "Kotlin int field", "VarHandle setRelease+getAcquire", "buffer.field-platform@$plat/varhandle-acq-rel") { n -> var x = 0L; for (i in 0 until n) { val o = 64 + ((i and 15) shl 2); Mem.vhSetRelease(tb, o, i); x += Mem.vhGetAcquire(tb, o) }; x }
  }
  if (Mem.hasUnsafe()) {
    bench("10", "Kotlin int field", "Unsafe putInt(addr)+getInt(addr)", "buffer.field-platform@$plat/unsafe-put-get") { n -> var x = 0L; for (i in 0 until n) { val a = addr + 64 + ((i and 15) shl 2); Mem.uPut(a, i); x += Mem.uGet(a) }; x }
  }
  if (nm) {
    bench("10", "Kotlin int field", "pinned int[] set+get [ART hidden API]", "buffer.field-platform@$plat/pinned-int-array") { n -> val a = T.NMI; var x = 0L; for (i in 0 until n) { val o = 16 + (i and 15); a[o] = i; x += a[o] }; x }
    bench("10", "Rust int field", "volatile read of pinned int[]", "buffer.field-rust@$plat/volatile-pinned-int-array") { n -> nmiLoop(n) }
  }
  bench("10", "Rust int field", "volatile pointer read", "buffer.field-rust@$plat/volatile-ptr") { n -> ptrLoop(n, 0, tb) }
  bench("10", "Rust int field", "atomic acquire load", "buffer.field-rust@$plat/atomic-acquire") { n -> ptrLoop(n, 1, tb) }
  bench("10", "Rust buffer address", "GetDirectBufferAddress (env in hand)", "buffer.address@$plat/get-direct-buffer-address") { n -> ptrLoop(n, 2, tb) }
  bench("10", "Rust buffer address", "GetDirectBufferCapacity (env in hand)", "buffer.address@$plat/get-direct-buffer-capacity") { n -> ptrLoop(n, 3, tb) }
  return l
}

fun main(args: Array<String>) {
  System.load(System.getProperty("floors.lib") ?: error("-Dfloors.lib=<path to libfloors> required"))
  if (System.getProperty("floors.quick") != null) { targetRoundNs = 2_000_000; warmupNs = 100_000_000; rounds = 7 }
  T.TB = init(Adder()).order(ByteOrder.nativeOrder())
  nm = isArt && pinArrays()
  println("# vm=${System.getProperty("java.vm.name")} ${System.getProperty("java.vm.version")} java=${System.getProperty("java.version")} os=${System.getProperty("os.name")} ${System.getProperty("os.version")} arch=${System.getProperty("os.arch")} cpus=${Runtime.getRuntime().availableProcessors()}")
  if (isArt) {
    val checkJni = try { val c = Class.forName("dalvik.system.VMRuntime"); c.getMethod("isCheckJniEnabled").invoke(c.getMethod("getRuntime").invoke(null)) } catch (t: Throwable) { "unknown: $t" }
    println("# checkJni=$checkJni")
  }
  val crit = addCrit(2, 3) == 5 && sFlatCrit(1, 2L, true, true, true, true, true, true, 3, 4) == 16 && tbTake(1) == 1 + T.TB.get(0)
  println("# criticalNative args arrive without env/class: $crit (on HotSpot the annotation is ignored and the C side is built for that)")
  for (k in 0..3) check(sUtfRegion(STR[k]) == intArrayOf(16, 32, 1024, 1024)[k]) { "string $k length" }
  check(sObjFromK(S(1, 2, true, true, false, false, false, false, 3, 4)) == 12)
  check(Mem.hasVh() || isArt) { "VarHandle" }
  println("# pinned arrays=$nm VarHandle=${Mem.hasVh()} Unsafe=${Mem.hasUnsafe()} round=${targetRoundNs / 1_000_000} ms warmup>=${warmupNs / 1_000_000} ms and 15 rounds, measured rounds=$rounds")
  println("#\tgroup\top\tmechanism\tmin_ns\tmedian_ns\talloc_B_per_op\tfirst_round_ns\tn")
  val groups = args.toSet()
  for (b in benches()) {
    if (groups.isNotEmpty() && b.group !in groups) continue
    println(measure(b))
  }
  println("# done blackhole=${blackhole and 1}")
}
