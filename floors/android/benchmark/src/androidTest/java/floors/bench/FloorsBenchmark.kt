package floors.bench

import androidx.benchmark.junit4.BenchmarkRule
import androidx.benchmark.junit4.measureRepeated
import androidx.test.ext.junit.runners.AndroidJUnit4
import floors.*
import org.junit.Assume
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.CharBuffer

object FloorsEnv {
    @Volatile var sink: Long = 0L
    var initialized = false
    var nm = false
    lateinit var tb: ByteBuffer
    var handle: Long = 0L
    var tbAddr: Long = 0L
    lateinit var ss: Array<S>
    lateinit var ms: Array<M>
    lateinit var list100: ArrayList<S>
    lateinit var arr100: Array<S>
    lateinit var f1: IntFn
    lateinit var f2: IntFn
    lateinit var f3: IntFn
    lateinit var f4: IntFn
    lateinit var boxedFn: (Int) -> Int
    lateinit var r1: RecFn
    lateinit var r2: RecFn
    lateinit var r3: RecFn
    lateinit var arr1k: ByteArray
    lateinit var arr64k: ByteArray
    lateinit var dbb1k: ByteBuffer
    lateinit var dbb64k: ByteBuffer

    private fun cyr(n: Int): String = buildString {
        for (i in 0 until n) append((0x430 + i % 32).toChar())
    }

    val STR = arrayOf(
        "abcdefghijklmnop",
        cyr(16),
        buildString { for (i in 0 until 1024) append('a' + i % 26) },
        cyr(512)
    )

    private fun pinArrays(): Boolean = try {
        val c = Class.forName("dalvik.system.VMRuntime")
        val rt = c.getMethod("getRuntime").invoke(null)
        val nma = c.getMethod("newNonMovableArray", Class::class.java, Int::class.javaPrimitiveType)
        val addr = c.getMethod("addressOf", Any::class.java)
        T.NM = nma.invoke(rt, java.lang.Byte.TYPE, 1 shl 20) as ByteArray
        T.NMI = nma.invoke(rt, Integer.TYPE, 4096) as IntArray
        setNm(addr.invoke(rt, T.NM) as Long, addr.invoke(rt, T.NMI) as Long)
        true
    } catch (_: Throwable) {
        false
    }

    @Synchronized
    fun ensureInit() {
        if (initialized) return
        System.loadLibrary("floors")
        T.TB = init(Adder()).order(ByteOrder.nativeOrder())
        tb = T.TB
        nm = pinArrays()
        handle = closureHandle()
        tbAddr = tbAddress()
        ss = Array(16) { k -> S(k, k.toLong() shl 20, true, false, true, false, true, k and 1 == 1, 7, k + 3) }
        ms = Array(16) { k -> M("abcdefghijklmnop", listOf("tag-one!", "tag-two!", "tag-3333"), true, 2.5 + k) }
        list100 = ArrayList<S>(100).apply {
            for (k in 0 until 100) add(S(k, k.toLong() shl 20, true, false, true, false, true, k and 1 == 1, 7, k + 3))
        }
        arr100 = list100.toTypedArray()
        f1 = RustIntFn(handle)
        f2 = RustIntFnPlain(handle)
        f3 = RustIntFnObj(handle)
        f4 = RustIntFnObjFast(handle)
        val h = handle
        boxedFn = { v -> cIntCrit(h, v) }
        r1 = RecCrit(handle)
        r2 = RecObjFast(handle)
        r3 = RecBuf(handle)
        arr1k = ByteArray(1024) { it.toByte() }
        arr64k = ByteArray(65536) { it.toByte() }
        dbb1k = ByteBuffer.allocateDirect(1024)
        dbb64k = ByteBuffer.allocateDirect(65536)
        initialized = true
    }
}

/**
 * Android ART microbenchmarks using `androidx.benchmark` (`BenchmarkRule`), preserving every
 * case and mechanism from `floors/android/kotlin/Main.kt`.
 */
@RunWith(AndroidJUnit4::class)
class FloorsBenchmark {

    @get:Rule
    val benchmarkRule = BenchmarkRule()

    companion object {
        @JvmStatic
        @BeforeClass
        fun setup() {
            FloorsEnv.ensureInit()
        }
    }

    // ---- Group 1: Rust -> Kotlin sync call (batch 200 in C) ----
    @Test fun g01_call_r2k_static_a() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 0) } }
    @Test fun g01_call_r2k_static_varargs() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 1) } }
    @Test fun g01_call_r2k_virtual_final() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 2) } }
    @Test fun g01_call_r2k_nonvirtual() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 3) } }
    @Test fun g01_call_r2k_interface() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 4) } }
    @Test fun g01_call_r2k_static_getenv() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 5) } }
    @Test fun g01_call_r2k_static_attach_daemon() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 6) } }
    @Test fun g01_call_r2k_static_attach() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 7) } }
    @Test fun g01_call_r2k_static_tls_env() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 8) } }
    @Test fun g01_env_lookup_getenv() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 9) } }
    @Test fun g01_env_lookup_attach_daemon() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 10) } }
    @Test fun g01_env_lookup_attach() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 11) } }
    @Test fun g01_env_lookup_tls_env() { benchmarkRule.measureRepeated { FloorsEnv.sink = loopCall(200, 12) } }

    // ---- Group 2: Kotlin -> Rust sync call ----
    @Test fun g02_call_k2r_external() { var i = 0; benchmarkRule.measureRepeated { FloorsEnv.sink = add(i++, 1).toLong() } }
    @Test fun g02_call_k2r_fast_native() { var i = 0; benchmarkRule.measureRepeated { FloorsEnv.sink = addFast(i++, 1).toLong() } }
    @Test fun g02_call_k2r_critical_native() { var i = 0; benchmarkRule.measureRepeated { FloorsEnv.sink = addCrit(i++, 1).toLong() } }

    // ---- Group 3a: Strings Rust -> Kotlin (batch 100 in C) ----
    private fun strR2K(w: Int, mode: Int) { benchmarkRule.measureRepeated { FloorsEnv.sink = strToK(100, w, mode) } }
    private fun strR2KNm(w: Int, mode: Int) { Assume.assumeTrue(FloorsEnv.nm); strR2K(w, mode) }

    @Test fun g03a_ascii16_new_string_utf() = strR2K(0, 0)
    @Test fun g03a_ascii16_new_string_utf16() = strR2K(0, 1)
    @Test fun g03a_ascii16_direct_buf_utf8() = strR2K(0, 2)
    @Test fun g03a_ascii16_direct_buf_latin1() = strR2K(0, 3)
    @Test fun g03a_ascii16_byte_array_utf8() = strR2K(0, 4)
    @Test fun g03a_ascii16_new_string_utf_alone() = strR2K(0, 5)
    @Test fun g03a_ascii16_new_string_utf16_alone() = strR2K(0, 6)
    @Test fun g03a_ascii16_pinned_array_utf8() = strR2KNm(0, 7)
    @Test fun g03a_ascii16_pinned_array_latin1() = strR2KNm(0, 8)

    @Test fun g03a_nonascii16_new_string_utf() = strR2K(1, 0)
    @Test fun g03a_nonascii16_new_string_utf16() = strR2K(1, 1)
    @Test fun g03a_nonascii16_direct_buf_utf8() = strR2K(1, 2)
    @Test fun g03a_nonascii16_byte_array_utf8() = strR2K(1, 4)
    @Test fun g03a_nonascii16_new_string_utf_alone() = strR2K(1, 5)
    @Test fun g03a_nonascii16_new_string_utf16_alone() = strR2K(1, 6)
    @Test fun g03a_nonascii16_pinned_array_utf8() = strR2KNm(1, 7)

    @Test fun g03a_ascii1k_new_string_utf() = strR2K(2, 0)
    @Test fun g03a_ascii1k_new_string_utf16() = strR2K(2, 1)
    @Test fun g03a_ascii1k_direct_buf_utf8() = strR2K(2, 2)
    @Test fun g03a_ascii1k_direct_buf_latin1() = strR2K(2, 3)
    @Test fun g03a_ascii1k_byte_array_utf8() = strR2K(2, 4)
    @Test fun g03a_ascii1k_new_string_utf_alone() = strR2K(2, 5)
    @Test fun g03a_ascii1k_new_string_utf16_alone() = strR2K(2, 6)
    @Test fun g03a_ascii1k_pinned_array_utf8() = strR2KNm(2, 7)
    @Test fun g03a_ascii1k_pinned_array_latin1() = strR2KNm(2, 8)

    @Test fun g03a_nonascii1k_new_string_utf() = strR2K(3, 0)
    @Test fun g03a_nonascii1k_new_string_utf16() = strR2K(3, 1)
    @Test fun g03a_nonascii1k_direct_buf_utf8() = strR2K(3, 2)
    @Test fun g03a_nonascii1k_byte_array_utf8() = strR2K(3, 4)
    @Test fun g03a_nonascii1k_new_string_utf_alone() = strR2K(3, 5)
    @Test fun g03a_nonascii1k_new_string_utf16_alone() = strR2K(3, 6)
    @Test fun g03a_nonascii1k_pinned_array_utf8() = strR2KNm(3, 7)

    // ---- Group 3b: Strings Kotlin -> Rust ----
    private fun strK2R(w: Int, mech: Int) {
        val s = FloorsEnv.STR[w]
        val tb = FloorsEnv.tb
        val enc = Charsets.UTF_8.newEncoder()
        when (mech) {
            0 -> benchmarkRule.measureRepeated { FloorsEnv.sink = sUtfChars(s).toLong() }
            1 -> benchmarkRule.measureRepeated { FloorsEnv.sink = sCritical(s).toLong() }
            2 -> benchmarkRule.measureRepeated { FloorsEnv.sink = sChars(s).toLong() }
            3 -> benchmarkRule.measureRepeated { FloorsEnv.sink = sRegion(s).toLong() }
            4 -> benchmarkRule.measureRepeated { FloorsEnv.sink = sUtfRegion(s).toLong() }
            5 -> benchmarkRule.measureRepeated { FloorsEnv.sink = bRegion(s.encodeToByteArray()).toLong() }
            6 -> benchmarkRule.measureRepeated { FloorsEnv.sink = bCritical(s.encodeToByteArray()).toLong() }
            7 -> benchmarkRule.measureRepeated { val b = s.encodeToByteArray(); tb.position(0); tb.put(b); FloorsEnv.sink = tbTake(b.size).toLong() }
            8 -> benchmarkRule.measureRepeated { FloorsEnv.sink = tbTake(encodeInto(s, tb, 0)).toLong() }
            9 -> { val a = T.scratch; benchmarkRule.measureRepeated { val m = encodeInto(s, a, 0); tb.position(0); tb.put(a, 0, m); FloorsEnv.sink = tbTake(m).toLong() } }
            10 -> benchmarkRule.measureRepeated { enc.reset(); tb.clear(); tb.limit(3 * s.length + 8); enc.encode(CharBuffer.wrap(s), tb, true); val p = tb.position(); tb.clear(); FloorsEnv.sink = tbTake(p).toLong() }
            11 -> { Assume.assumeTrue(FloorsEnv.nm); val a = T.NM; benchmarkRule.measureRepeated { FloorsEnv.sink = nmTake(encodeInto(s, a, 0)).toLong() } }
        }
    }

    @Test fun g03b_ascii16_get_string_utf_chars() = strK2R(0, 0)
    @Test fun g03b_ascii16_get_string_critical() = strK2R(0, 1)
    @Test fun g03b_ascii16_get_string_chars() = strK2R(0, 2)
    @Test fun g03b_ascii16_get_string_region() = strK2R(0, 3)
    @Test fun g03b_ascii16_get_string_utf_region() = strK2R(0, 4)
    @Test fun g03b_ascii16_encode_byte_array_region() = strK2R(0, 5)
    @Test fun g03b_ascii16_encode_byte_array_critical() = strK2R(0, 6)
    @Test fun g03b_ascii16_encode_direct_buf_critical() = strK2R(0, 7)
    @Test fun g03b_ascii16_kotlin_utf8_direct_buf_critical() = strK2R(0, 8)
    @Test fun g03b_ascii16_kotlin_utf8_array_bulk_critical() = strK2R(0, 9)
    @Test fun g03b_ascii16_charset_encoder_direct_buf_critical() = strK2R(0, 10)
    @Test fun g03b_ascii16_kotlin_utf8_pinned_array_critical() = strK2R(0, 11)

    @Test fun g03b_nonascii16_get_string_utf_chars() = strK2R(1, 0)
    @Test fun g03b_nonascii16_get_string_critical() = strK2R(1, 1)
    @Test fun g03b_nonascii16_get_string_chars() = strK2R(1, 2)
    @Test fun g03b_nonascii16_get_string_region() = strK2R(1, 3)
    @Test fun g03b_nonascii16_get_string_utf_region() = strK2R(1, 4)
    @Test fun g03b_nonascii16_encode_byte_array_region() = strK2R(1, 5)
    @Test fun g03b_nonascii16_encode_byte_array_critical() = strK2R(1, 6)
    @Test fun g03b_nonascii16_encode_direct_buf_critical() = strK2R(1, 7)
    @Test fun g03b_nonascii16_kotlin_utf8_direct_buf_critical() = strK2R(1, 8)
    @Test fun g03b_nonascii16_kotlin_utf8_array_bulk_critical() = strK2R(1, 9)
    @Test fun g03b_nonascii16_charset_encoder_direct_buf_critical() = strK2R(1, 10)
    @Test fun g03b_nonascii16_kotlin_utf8_pinned_array_critical() = strK2R(1, 11)

    @Test fun g03b_ascii1k_get_string_utf_chars() = strK2R(2, 0)
    @Test fun g03b_ascii1k_get_string_critical() = strK2R(2, 1)
    @Test fun g03b_ascii1k_get_string_chars() = strK2R(2, 2)
    @Test fun g03b_ascii1k_get_string_region() = strK2R(2, 3)
    @Test fun g03b_ascii1k_get_string_utf_region() = strK2R(2, 4)
    @Test fun g03b_ascii1k_encode_byte_array_region() = strK2R(2, 5)
    @Test fun g03b_ascii1k_encode_byte_array_critical() = strK2R(2, 6)
    @Test fun g03b_ascii1k_encode_direct_buf_critical() = strK2R(2, 7)
    @Test fun g03b_ascii1k_kotlin_utf8_direct_buf_critical() = strK2R(2, 8)
    @Test fun g03b_ascii1k_kotlin_utf8_array_bulk_critical() = strK2R(2, 9)
    @Test fun g03b_ascii1k_charset_encoder_direct_buf_critical() = strK2R(2, 10)
    @Test fun g03b_ascii1k_kotlin_utf8_pinned_array_critical() = strK2R(2, 11)

    @Test fun g03b_nonascii1k_get_string_utf_chars() = strK2R(3, 0)
    @Test fun g03b_nonascii1k_get_string_critical() = strK2R(3, 1)
    @Test fun g03b_nonascii1k_get_string_chars() = strK2R(3, 2)
    @Test fun g03b_nonascii1k_get_string_region() = strK2R(3, 3)
    @Test fun g03b_nonascii1k_get_string_utf_region() = strK2R(3, 4)
    @Test fun g03b_nonascii1k_encode_byte_array_region() = strK2R(3, 5)
    @Test fun g03b_nonascii1k_encode_byte_array_critical() = strK2R(3, 6)
    @Test fun g03b_nonascii1k_encode_direct_buf_critical() = strK2R(3, 7)
    @Test fun g03b_nonascii1k_kotlin_utf8_direct_buf_critical() = strK2R(3, 8)
    @Test fun g03b_nonascii1k_kotlin_utf8_array_bulk_critical() = strK2R(3, 9)
    @Test fun g03b_nonascii1k_charset_encoder_direct_buf_critical() = strK2R(3, 10)
    @Test fun g03b_nonascii1k_kotlin_utf8_pinned_array_critical() = strK2R(3, 11)

    // ---- Group 4: Bytes (R->K batch 20 in C) ----
    @Test fun g04_bytes_r2k_1k_byte_array_region() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 1024, 0) } }
    @Test fun g04_bytes_r2k_1k_new_direct_byte_buffer() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 1024, 1) } }
    @Test fun g04_bytes_r2k_1k_shared_direct_buf() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 1024, 2) } }
    @Test fun g04_bytes_k2r_1k_get_byte_array_region() { benchmarkRule.measureRepeated { FloorsEnv.sink = bRegion(FloorsEnv.arr1k).toLong() } }
    @Test fun g04_bytes_k2r_1k_get_primitive_array_critical() { benchmarkRule.measureRepeated { FloorsEnv.sink = bCritical(FloorsEnv.arr1k).toLong() } }
    @Test fun g04_bytes_k2r_1k_get_byte_array_elements() { benchmarkRule.measureRepeated { FloorsEnv.sink = bElements(FloorsEnv.arr1k).toLong() } }
    @Test fun g04_bytes_k2r_1k_direct_buf_addr_cap() { benchmarkRule.measureRepeated { FloorsEnv.sink = dbbAddr(FloorsEnv.dbb1k).toLong() } }
    @Test fun g04_bytes_k2r_1k_shared_direct_buf_critical() { benchmarkRule.measureRepeated { FloorsEnv.sink = tbTake(1024).toLong() } }
    @Test fun g04_bytes_k2r_1k_array_put_direct_buf_critical() { val tb = FloorsEnv.tb; val a = FloorsEnv.arr1k; benchmarkRule.measureRepeated { tb.position(0); tb.put(a); FloorsEnv.sink = tbTake(1024).toLong() } }

    @Test fun g04_bytes_r2k_64k_byte_array_region() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 65536, 0) } }
    @Test fun g04_bytes_r2k_64k_new_direct_byte_buffer() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 65536, 1) } }
    @Test fun g04_bytes_r2k_64k_shared_direct_buf() { benchmarkRule.measureRepeated { FloorsEnv.sink = bytesToK(20, 65536, 2) } }
    @Test fun g04_bytes_k2r_64k_get_byte_array_region() { benchmarkRule.measureRepeated { FloorsEnv.sink = bRegion(FloorsEnv.arr64k).toLong() } }
    @Test fun g04_bytes_k2r_64k_get_primitive_array_critical() { benchmarkRule.measureRepeated { FloorsEnv.sink = bCritical(FloorsEnv.arr64k).toLong() } }
    @Test fun g04_bytes_k2r_64k_get_byte_array_elements() { benchmarkRule.measureRepeated { FloorsEnv.sink = bElements(FloorsEnv.arr64k).toLong() } }
    @Test fun g04_bytes_k2r_64k_direct_buf_addr_cap() { benchmarkRule.measureRepeated { FloorsEnv.sink = dbbAddr(FloorsEnv.dbb64k).toLong() } }
    @Test fun g04_bytes_k2r_64k_shared_direct_buf_critical() { benchmarkRule.measureRepeated { FloorsEnv.sink = tbTake(65536).toLong() } }
    @Test fun g04_bytes_k2r_64k_array_put_direct_buf_critical() { val tb = FloorsEnv.tb; val a = FloorsEnv.arr64k; benchmarkRule.measureRepeated { tb.position(0); tb.put(a); FloorsEnv.sink = tbTake(65536).toLong() } }

    // ---- Group 5: Records ----
    @Test fun g05_scalar_r2k_new_object() { benchmarkRule.measureRepeated { FloorsEnv.sink = sToK(100, 0) } }
    @Test fun g05_scalar_r2k_flattened_args() { benchmarkRule.measureRepeated { FloorsEnv.sink = sToK(100, 1) } }
    @Test fun g05_scalar_r2k_flattened_args_build() { benchmarkRule.measureRepeated { FloorsEnv.sink = sToK(100, 2) } }
    @Test fun g05_scalar_r2k_direct_buf() { benchmarkRule.measureRepeated { FloorsEnv.sink = sToK(100, 3) } }
    @Test fun g05_scalar_r2k_direct_buf_build() { benchmarkRule.measureRepeated { FloorsEnv.sink = sToK(100, 4) } }
    @Test fun g05_scalar_k2r_object_get_fields() { var i = 0; val ss = FloorsEnv.ss; benchmarkRule.measureRepeated { FloorsEnv.sink = sObjFromK(ss[(i++) and 15]).toLong() } }
    @Test fun g05_scalar_k2r_flattened_external() { var i = 0; val ss = FloorsEnv.ss; benchmarkRule.measureRepeated { val s = ss[(i++) and 15]; FloorsEnv.sink = sFlat(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j).toLong() } }
    @Test fun g05_scalar_k2r_flattened_fast_native() { var i = 0; val ss = FloorsEnv.ss; benchmarkRule.measureRepeated { val s = ss[(i++) and 15]; FloorsEnv.sink = sFlatFast(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j).toLong() } }
    @Test fun g05_scalar_k2r_flattened_critical_native() { var i = 0; val ss = FloorsEnv.ss; benchmarkRule.measureRepeated { val s = ss[(i++) and 15]; FloorsEnv.sink = sFlatCrit(s.a, s.b, s.c, s.d, s.e, s.f, s.g, s.h, s.i, s.j).toLong() } }
    @Test fun g05_scalar_k2r_direct_buf_critical() { var i = 0; val ss = FloorsEnv.ss; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { writeS(tb, 0, ss[(i++) and 15]); FloorsEnv.sink = sBufCrit().toLong() } }
    @Test fun g05_scalar_k2r_pinned_int_array_critical() {
        Assume.assumeTrue(FloorsEnv.nm)
        var i = 0; val ss = FloorsEnv.ss; val a = T.NMI
        benchmarkRule.measureRepeated {
            val s = ss[(i++) and 15]
            a[0] = s.a; a[2] = s.b.toInt(); a[3] = (s.b shr 32).toInt()
            a[4] = (if (s.c) 1 else 0) or (if (s.d) 0x100 else 0) or (if (s.e) 0x10000 else 0) or (if (s.f) 0x1000000 else 0)
            a[5] = (if (s.g) 1 else 0) or (if (s.h) 0x100 else 0); a[6] = s.i; a[7] = s.j
            FloorsEnv.sink = sNmCrit().toLong()
        }
    }

    @Test fun g05_mixed_r2k_objects() { benchmarkRule.measureRepeated { FloorsEnv.sink = mToK(50, 0) } }
    @Test fun g05_mixed_r2k_flattened_args() { benchmarkRule.measureRepeated { FloorsEnv.sink = mToK(50, 1) } }
    @Test fun g05_mixed_r2k_direct_buf() { benchmarkRule.measureRepeated { FloorsEnv.sink = mToK(50, 2) } }
    @Test fun g05_mixed_r2k_pinned_byte_array() { Assume.assumeTrue(FloorsEnv.nm); benchmarkRule.measureRepeated { FloorsEnv.sink = mToK(50, 3) } }
    @Test fun g05_mixed_k2r_object_get_fields() { var i = 0; val ms = FloorsEnv.ms; benchmarkRule.measureRepeated { FloorsEnv.sink = mObjFromK(ms[(i++) and 15]).toLong() } }
    @Test fun g05_mixed_k2r_flattened_args() { var i = 0; val ms = FloorsEnv.ms; benchmarkRule.measureRepeated { val m = ms[(i++) and 15]; val sc = m.score; FloorsEnv.sink = mFlatFromK(m.name, m.tags.toTypedArray(), m.flag, sc != null, sc ?: 0.0).toLong() } }
    @Test fun g05_mixed_k2r_direct_buf_critical() {
        var i = 0; val ms = FloorsEnv.ms; val tb = FloorsEnv.tb
        benchmarkRule.measureRepeated {
            val m = ms[(i++) and 15]
            var p = 0
            val ln = encodeInto(m.name, tb, p + 4); tb.putInt(p, ln); p += 4 + ln
            tb.putInt(p, m.tags.size); p += 4
            for (t in m.tags) { val lt = encodeInto(t, tb, p + 4); tb.putInt(p, lt); p += 4 + lt }
            tb.put(p++, if (m.flag) 1 else 0)
            val sc = m.score
            tb.put(p++, if (sc != null) 1 else 0)
            if (sc != null) { tb.putDouble(p, sc); p += 8 }
            FloorsEnv.sink = mBufCrit(p).toLong()
        }
    }

    @Test fun g05_list100_r2k_object_array() { benchmarkRule.measureRepeated { FloorsEnv.sink = sListToK(10, 0) } }
    @Test fun g05_list100_r2k_array_list() { benchmarkRule.measureRepeated { FloorsEnv.sink = sListToK(10, 1) } }
    @Test fun g05_list100_r2k_direct_buf_build() { benchmarkRule.measureRepeated { FloorsEnv.sink = sListToK(10, 2) } }
    @Test fun g05_list100_r2k_direct_buf_no_obj() { benchmarkRule.measureRepeated { FloorsEnv.sink = sListToK(10, 3) } }
    @Test fun g05_list100_k2r_list_get_fields() { benchmarkRule.measureRepeated { FloorsEnv.sink = sListFromK(FloorsEnv.list100).toLong() } }
    @Test fun g05_list100_k2r_array_get_fields() { benchmarkRule.measureRepeated { FloorsEnv.sink = sArrFromK(FloorsEnv.arr100).toLong() } }
    @Test fun g05_list100_k2r_direct_buf_critical() {
        val tb = FloorsEnv.tb; val list100 = FloorsEnv.list100
        benchmarkRule.measureRepeated {
            for (k in 0 until 100) writeS(tb, 32 * k, list100[k])
            FloorsEnv.sink = sListBufCrit(100).toLong()
        }
    }

    // ---- Group 6: Closures Kotlin -> Rust ----
    @Test fun g06_closure_int_static_external() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { FloorsEnv.sink = cInt(h, i++).toLong() } }
    @Test fun g06_closure_int_static_fast_native() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { FloorsEnv.sink = cIntFast(h, i++).toLong() } }
    @Test fun g06_closure_int_static_critical_native() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { FloorsEnv.sink = cIntCrit(h, i++).toLong() } }
    @Test fun g06_closure_int_fun_interface_critical() { var i = 0; val f = FloorsEnv.f1; benchmarkRule.measureRepeated { FloorsEnv.sink = f.invoke(i++).toLong() } }
    @Test fun g06_closure_int_fun_interface_external() { var i = 0; val f = FloorsEnv.f2; benchmarkRule.measureRepeated { FloorsEnv.sink = f.invoke(i++).toLong() } }
    @Test fun g06_closure_int_instance_external() { var i = 0; val f = FloorsEnv.f3; benchmarkRule.measureRepeated { FloorsEnv.sink = f.invoke(i++).toLong() } }
    @Test fun g06_closure_int_instance_fast_native() { var i = 0; val f = FloorsEnv.f4; benchmarkRule.measureRepeated { FloorsEnv.sink = f.invoke(i++).toLong() } }
    @Test fun g06_closure_int_boxed_lambda_critical() { var i = 0; val g = FloorsEnv.boxedFn; benchmarkRule.measureRepeated { FloorsEnv.sink = g((i++) + 1000).toLong() } }
    @Test fun g06_closure_rec_fun_interface_critical_prims() { var i = 0; val ss = FloorsEnv.ss; val r = FloorsEnv.r1; benchmarkRule.measureRepeated { FloorsEnv.sink = if (r.invoke(ss[(i++) and 15])) 1L else 0L } }
    @Test fun g06_closure_rec_fun_interface_fast_object() { var i = 0; val ss = FloorsEnv.ss; val r = FloorsEnv.r2; benchmarkRule.measureRepeated { FloorsEnv.sink = if (r.invoke(ss[(i++) and 15])) 1L else 0L } }
    @Test fun g06_closure_rec_fun_interface_direct_buf_critical() { var i = 0; val ss = FloorsEnv.ss; val r = FloorsEnv.r3; benchmarkRule.measureRepeated { FloorsEnv.sink = if (r.invoke(ss[(i++) and 15])) 1L else 0L } }

    // ---- Group 7: Async ----
    @Test fun g07_async_no_suspend_plain_callback() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(100, 0) } }
    @Test fun g07_async_no_suspend_stdlib_start_coroutine() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(100, 1) } }
    @Test fun g07_async_no_suspend_kotlinx_unconfined() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(100, 2) } }
    @Test fun g07_async_suspend_stdlib_parked_futex() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(20, 3) } }
    @Test fun g07_async_suspend_kotlinx_default_futex() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(20, 4) } }
    @Test fun g07_async_suspend_worker_park_futex() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(20, 5) } }
    @Test fun g07_async_suspend_worker_park_spin() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(50, 6) } }
    @Test fun g07_async_wake_native_pingpong_futex() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(100, 7) } }
    @Test fun g07_async_wake_native_pingpong_spin() { benchmarkRule.measureRepeated { FloorsEnv.sink = asyncLoop(500, 8) } }

    // ---- Group 8: Events ----
    @Test fun g08_event_small_external() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { emit(h, i++, 0.5) } }
    @Test fun g08_event_small_fast_native() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { emitFast(h, i++, 0.5) } }
    @Test fun g08_event_small_critical_native() { var i = 0; val h = FloorsEnv.handle; benchmarkRule.measureRepeated { emitCrit(h, i++, 0.5) } }
    @Test fun g08_event_small_direct_buf_critical() { var i = 0; val h = FloorsEnv.handle; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { tb.putInt(0, i++); tb.putDouble(4, 0.5); emitBufCrit(h, 12) } }
    @Test fun g08_event_string16_fast_native_utf_region() { val h = FloorsEnv.handle; val s = FloorsEnv.STR[0]; benchmarkRule.measureRepeated { emitStrFast(h, s) } }
    @Test fun g08_event_string16_direct_buf_critical() { val h = FloorsEnv.handle; val s = FloorsEnv.STR[0]; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { emitBufCrit(h, encodeInto(s, tb, 0)) } }

    // ---- Group 9: References ----
    @Test fun g09_ref_1t_global() { benchmarkRule.measureRepeated { FloorsEnv.sink = refLoop(200, 0) } }
    @Test fun g09_ref_1t_local() { benchmarkRule.measureRepeated { FloorsEnv.sink = refLoop(200, 1) } }
    @Test fun g09_ref_1t_weak_global() { benchmarkRule.measureRepeated { FloorsEnv.sink = refLoop(200, 2) } }
    @Test fun g09_ref_1t_weak_upgrade_local() { benchmarkRule.measureRepeated { FloorsEnv.sink = refLoop(200, 3) } }
    @Test fun g09_ref_4t_global() { benchmarkRule.measureRepeated { FloorsEnv.sink = refParallel(2000, 0, 4) } }
    @Test fun g09_ref_4t_local() { benchmarkRule.measureRepeated { FloorsEnv.sink = refParallel(2000, 1, 4) } }
    @Test fun g09_ref_4t_weak_global() { benchmarkRule.measureRepeated { FloorsEnv.sink = refParallel(2000, 2, 4) } }
    @Test fun g09_ref_4t_weak_upgrade_local() { benchmarkRule.measureRepeated { FloorsEnv.sink = refParallel(2000, 3, 4) } }

    // ---- Group 10: Shared memory / buffers ----
    @Test fun g10_buf_platform_put_get() { var i = 0; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { val o = 64 + (((i++) and 15) shl 2); tb.putInt(o, i); FloorsEnv.sink = tb.getInt(o).toLong() } }
    @Test fun g10_buf_platform_get() { var i = 0; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { FloorsEnv.sink = tb.getInt(64 + (((i++) and 15) shl 2)).toLong() } }
    @Test fun g10_buf_platform_put() { var i = 0; val tb = FloorsEnv.tb; benchmarkRule.measureRepeated { tb.putInt(64 + (((i++) and 15) shl 2), i) } }
    @Test fun g10_buf_platform_unsafe_put_get() {
        Assume.assumeTrue(Mem.hasUnsafe())
        var i = 0; val addr = FloorsEnv.tbAddr
        benchmarkRule.measureRepeated { val a = addr + 64 + (((i++) and 15) shl 2); Mem.uPut(a, i); FloorsEnv.sink = Mem.uGet(a).toLong() }
    }
    @Test fun g10_buf_platform_pinned_int_array() {
        Assume.assumeTrue(FloorsEnv.nm)
        var i = 0; val a = T.NMI
        benchmarkRule.measureRepeated { val o = 16 + ((i++) and 15); a[o] = i; FloorsEnv.sink = a[o].toLong() }
    }
    @Test fun g10_buf_rust_volatile_pinned_int_array() {
        Assume.assumeTrue(FloorsEnv.nm)
        benchmarkRule.measureRepeated { FloorsEnv.sink = nmiLoop(500) }
    }
    @Test fun g10_buf_rust_volatile_ptr() { benchmarkRule.measureRepeated { FloorsEnv.sink = ptrLoop(500, 0, FloorsEnv.tb) } }
    @Test fun g10_buf_rust_atomic_acquire() { benchmarkRule.measureRepeated { FloorsEnv.sink = ptrLoop(500, 1, FloorsEnv.tb) } }
    @Test fun g10_buf_address_get_addr() { benchmarkRule.measureRepeated { FloorsEnv.sink = ptrLoop(500, 2, FloorsEnv.tb) } }
    @Test fun g10_buf_address_get_cap() { benchmarkRule.measureRepeated { FloorsEnv.sink = ptrLoop(500, 3, FloorsEnv.tb) } }
}
