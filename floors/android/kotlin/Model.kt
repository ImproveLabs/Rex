package floors

import dalvik.annotation.optimization.FastNative
import java.nio.ByteBuffer
import java.util.concurrent.locks.LockSupport
import kotlin.coroutines.Continuation
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.resume
import kotlin.coroutines.startCoroutine
import kotlin.coroutines.suspendCoroutine
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.launch

data class S(val a: Int, val b: Long, val c: Boolean, val d: Boolean, val e: Boolean, val f: Boolean, val g: Boolean, val h: Boolean, val i: Int, val j: Int)
data class M(val name: String, val tags: List<String>, val flag: Boolean, val score: Double?)

interface IAdder { fun add(a: Int, b: Int): Int }
class Adder : IAdder { override fun add(a: Int, b: Int): Int = a + b }

fun sumS(s: S): Int = s.a + s.b.toInt() + (if (s.c) 1 else 0) + (if (s.d) 1 else 0) + (if (s.e) 1 else 0) +
  (if (s.f) 1 else 0) + (if (s.g) 1 else 0) + (if (s.h) 1 else 0) + s.i + s.j

fun readS(b: ByteBuffer, o: Int): S = S(b.getInt(o), b.getLong(o + 8), b.get(o + 16).toInt() != 0, b.get(o + 17).toInt() != 0,
  b.get(o + 18).toInt() != 0, b.get(o + 19).toInt() != 0, b.get(o + 20).toInt() != 0, b.get(o + 21).toInt() != 0, b.getInt(o + 24), b.getInt(o + 28))

fun sumSAt(b: ByteBuffer, o: Int): Int = b.getInt(o) + b.getLong(o + 8).toInt() + b.get(o + 16) + b.get(o + 17) + b.get(o + 18) +
  b.get(o + 19) + b.get(o + 20) + b.get(o + 21) + b.getInt(o + 24) + b.getInt(o + 28)

fun writeS(b: ByteBuffer, o: Int, s: S) {
  b.putInt(o, s.a); b.putLong(o + 8, s.b)
  b.put(o + 16, if (s.c) 1 else 0); b.put(o + 17, if (s.d) 1 else 0); b.put(o + 18, if (s.e) 1 else 0)
  b.put(o + 19, if (s.f) 1 else 0); b.put(o + 20, if (s.g) 1 else 0); b.put(o + 21, if (s.h) 1 else 0)
  b.putInt(o + 24, s.i); b.putInt(o + 28, s.j)
}

/** UTF-8 straight into a ByteBuffer, absolute puts. */
fun encodeInto(s: String, b: ByteBuffer, off0: Int): Int {
  var o = off0
  var i = 0
  val n = s.length
  while (i < n) {
    val c = s[i].code
    if (c < 0x80) b.put(o++, c.toByte())
    else if (c < 0x800) { b.put(o++, (0xC0 or (c shr 6)).toByte()); b.put(o++, (0x80 or (c and 63)).toByte()) }
    else if (c in 0xD800..0xDBFF && i + 1 < n) {
      val cp = 0x10000 + ((c - 0xD800) shl 10) + (s[++i].code - 0xDC00)
      b.put(o++, (0xF0 or (cp shr 18)).toByte()); b.put(o++, (0x80 or ((cp shr 12) and 63)).toByte())
      b.put(o++, (0x80 or ((cp shr 6) and 63)).toByte()); b.put(o++, (0x80 or (cp and 63)).toByte())
    } else { b.put(o++, (0xE0 or (c shr 12)).toByte()); b.put(o++, (0x80 or ((c shr 6) and 63)).toByte()); b.put(o++, (0x80 or (c and 63)).toByte()) }
    i++
  }
  return o - off0
}

/** UTF-8 into a ByteArray (then one bulk put). */
fun encodeInto(s: String, b: ByteArray, off0: Int): Int {
  var o = off0
  var i = 0
  val n = s.length
  while (i < n) {
    val c = s[i].code
    if (c < 0x80) b[o++] = c.toByte()
    else if (c < 0x800) { b[o++] = (0xC0 or (c shr 6)).toByte(); b[o++] = (0x80 or (c and 63)).toByte() }
    else if (c in 0xD800..0xDBFF && i + 1 < n) {
      val cp = 0x10000 + ((c - 0xD800) shl 10) + (s[++i].code - 0xDC00)
      b[o++] = (0xF0 or (cp shr 18)).toByte(); b[o++] = (0x80 or ((cp shr 12) and 63)).toByte()
      b[o++] = (0x80 or ((cp shr 6) and 63)).toByte(); b[o++] = (0x80 or (cp and 63)).toByte()
    } else { b[o++] = (0xE0 or (c shr 12)).toByte(); b[o++] = (0x80 or ((c shr 6) and 63)).toByte(); b[o++] = (0x80 or (c and 63)).toByte() }
    i++
  }
  return o - off0
}

/** What native code calls. Every object a target builds is stored in [sink] so it cannot be scalar-replaced. */
object T {
  @JvmField var TB: ByteBuffer = ByteBuffer.allocateDirect(8)
  @JvmField val scratch = ByteArray(1 shl 20)
  @JvmField @Volatile var sink: Any? = null
  /** ART only: non-movable arrays whose address native code keeps (hidden VMRuntime API). */
  @JvmField var NM: ByteArray = ByteArray(0)
  @JvmField var NMI: IntArray = IntArray(0)

  @JvmStatic fun takeNmUtf8(len: Int): Int { val s = String(NM, 0, len, Charsets.UTF_8); sink = s; return s.length }
  @JvmStatic fun takeNmLatin1(len: Int): Int { val s = String(NM, 0, len, Charsets.ISO_8859_1); sink = s; return s.length }
  @JvmStatic fun takeMNm(len: Int): Int {
    val a = NM
    var p = 0
    fun i32(o: Int) = (a[o].toInt() and 255) or ((a[o + 1].toInt() and 255) shl 8) or ((a[o + 2].toInt() and 255) shl 16) or (a[o + 3].toInt() shl 24)
    var l = i32(p); val name = String(a, p + 4, l, Charsets.UTF_8); p += 4 + l
    val cnt = i32(p); p += 4
    val tags = ArrayList<String>(cnt)
    for (k in 0 until cnt) { l = i32(p); tags.add(String(a, p + 4, l, Charsets.UTF_8)); p += 4 + l }
    val flag = a[p++].toInt() != 0
    val has = a[p++].toInt() != 0
    val score = if (has) java.lang.Double.longBitsToDouble((i32(p).toLong() and 0xffffffffL) or (i32(p + 4).toLong() shl 32)) else null
    val m = M(name, tags, flag, score); sink = m; return takeM(m)
  }

  @JvmStatic fun add(a: Int, b: Int): Int = a + b
  @JvmStatic fun takeStr(s: String): Int = s.length
  @JvmStatic fun takeBufUtf8(len: Int): Int {
    TB.position(0); TB.get(scratch, 0, len)
    val s = String(scratch, 0, len, Charsets.UTF_8); sink = s; return s.length
  }
  @JvmStatic fun takeBufLatin1(len: Int): Int {
    TB.position(0); TB.get(scratch, 0, len)
    val s = String(scratch, 0, len, Charsets.ISO_8859_1); sink = s; return s.length
  }
  @JvmStatic fun takeBytesUtf8(b: ByteArray): Int { val s = String(b, Charsets.UTF_8); sink = s; return s.length }
  @JvmStatic fun takeBytes(b: ByteArray): Int = b[b.size - 1] + b.size
  @JvmStatic fun takeDbb(b: ByteBuffer): Int = b.get(b.capacity() - 1) + b.capacity()
  @JvmStatic fun takeTb(len: Int): Int = TB.get(len - 1) + len

  @JvmStatic fun takeS(s: S): Int = sumS(s)
  @JvmStatic fun takeSFlat(a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, h: Boolean, i: Int, j: Int): Int =
    a + b.toInt() + (if (c) 1 else 0) + (if (d) 1 else 0) + (if (e) 1 else 0) + (if (f) 1 else 0) + (if (g) 1 else 0) + (if (h) 1 else 0) + i + j
  @JvmStatic fun takeSFlatBuild(a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, h: Boolean, i: Int, j: Int): Int {
    val s = S(a, b, c, d, e, f, g, h, i, j); sink = s; return sumS(s)
  }
  @JvmStatic fun takeSBuf(): Int = sumSAt(TB, 0)
  @JvmStatic fun takeSBufBuild(): Int { val s = readS(TB, 0); sink = s; return sumS(s) }

  @JvmStatic fun takeM(m: M): Int {
    var s = m.name.length + (if (m.flag) 1 else 0) + (m.score?.toInt() ?: 0)
    for (t in m.tags) s += t.length
    return s
  }
  @JvmStatic fun takeMFlat(name: String, tags: Array<String>, flag: Boolean, has: Boolean, score: Double): Int {
    val m = M(name, tags.asList(), flag, if (has) score else null); sink = m; return takeM(m)
  }
  @JvmStatic fun takeMBuf(len: Int): Int {
    val a = scratch
    TB.position(0); TB.get(a, 0, len)
    val bb = TB
    var p = 0
    var l = bb.getInt(p); val name = String(a, p + 4, l, Charsets.UTF_8); p += 4 + l
    val cnt = bb.getInt(p); p += 4
    val tags = ArrayList<String>(cnt)
    for (k in 0 until cnt) { l = bb.getInt(p); tags.add(String(a, p + 4, l, Charsets.UTF_8)); p += 4 + l }
    val flag = a[p++].toInt() != 0
    val has = a[p++].toInt() != 0
    val score = if (has) bb.getDouble(p) else null
    val m = M(name, tags, flag, score); sink = m; return takeM(m)
  }
  @JvmStatic fun takeSArr(arr: Array<S>): Int { val l = arr.asList(); sink = l; var s = 0; for (x in l) s += sumS(x); return s }
  @JvmStatic fun takeSList(l: List<S>): Int { var s = 0; for (x in l) s += sumS(x); return s }
  @JvmStatic fun takeSListBuf(cnt: Int): Int {
    val l = ArrayList<S>(cnt); for (k in 0 until cnt) l.add(readS(TB, 32 * k)); sink = l
    var s = 0; for (x in l) s += sumS(x); return s
  }
  @JvmStatic fun takeSListBufNoObj(cnt: Int): Int { var s = 0; for (k in 0 until cnt) s += sumSAt(TB, 32 * k); return s }
}

// ---- closures Kotlin -> Rust ----
fun interface IntFn { fun invoke(x: Int): Int }
class RustIntFn(@JvmField val handle: Long) : IntFn { override fun invoke(x: Int): Int = cIntCrit(handle, x) }
class RustIntFnPlain(@JvmField val handle: Long) : IntFn { override fun invoke(x: Int): Int = cInt(handle, x) }
class RustIntFnObj(@JvmField val handle: Long) : IntFn { external override fun invoke(x: Int): Int }
class RustIntFnObjFast(@JvmField val handle: Long) : IntFn { @FastNative external override fun invoke(x: Int): Int }

fun interface RecFn { fun invoke(s: S): Boolean }
class RecCrit(@JvmField val h: Long) : RecFn { override fun invoke(s: S): Boolean = cRecCrit(h, s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j) }
class RecObjFast(@JvmField val h: Long) : RecFn { override fun invoke(s: S): Boolean = cRecObjFast(h, s) }
class RecBuf(@JvmField val h: Long) : RecFn { override fun invoke(s: S): Boolean { writeS(T.TB, 0, s); return cRecBufCrit(h) } }

// ---- async: Rust starts Kotlin work and awaits it ----
class Done(@JvmField val h: Long) : Continuation<Int> {
  override val context: CoroutineContext get() = EmptyCoroutineContext
  override fun resumeWith(result: Result<Int>) { complete(h, result.getOrThrow()) }
}

object Worker {
  private val RAW = Any()
  @Volatile private var job: Any? = null
  @Volatile private var rawHandle = 0L
  @JvmField var counter = 0
  private val thread = Thread({ loop() }, "floors-worker").apply { isDaemon = true; start() }
  private fun loop() {
    while (true) {
      var j = job
      while (j == null) { LockSupport.park(this); j = job }
      job = null
      @Suppress("UNCHECKED_CAST")
      if (j === RAW) complete(rawHandle, ++counter) else (j as Continuation<Int>).resume(++counter)
    }
  }
  fun submit(c: Continuation<Int>) { job = c; LockSupport.unpark(thread) }
  fun submitRaw(h: Long) { rawHandle = h; job = RAW; LockSupport.unpark(thread) }
}

@OptIn(DelicateCoroutinesApi::class)
object Async {
  @JvmField var counter = 0
  /** Plain callback: no coroutine at all. */
  @JvmStatic fun start0(h: Long) { complete(h, ++counter) }
  /** Stdlib coroutine that returns without suspending. */
  @JvmStatic fun start1(h: Long) { val b: suspend () -> Int = { ++counter }; b.startCoroutine(Done(h)) }
  /** kotlinx launch on Dispatchers.Unconfined, no suspension. */
  @JvmStatic fun start2(h: Long) { GlobalScope.launch(Dispatchers.Unconfined) { complete(h, ++counter) } }
  /** Stdlib coroutine that suspends and is resumed by another (parked) Kotlin thread. */
  @JvmStatic fun start3(h: Long) { val b: suspend () -> Int = { suspendCoroutine { c -> Worker.submit(c) } }; b.startCoroutine(Done(h)) }
  /** kotlinx launch on Dispatchers.Default. */
  @JvmStatic fun start4(h: Long) { GlobalScope.launch(Dispatchers.Default) { complete(h, ++counter) } }
  /** No coroutine: unpark a Kotlin worker that calls back. */
  @JvmStatic fun start5(h: Long) { Worker.submitRaw(h) }
}
