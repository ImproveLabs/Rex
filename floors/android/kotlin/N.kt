// The native methods (registered by libfloors's JNI_OnLoad). Top-level externals are static methods of floors.N.
@file:JvmName("N")
package floors

import dalvik.annotation.optimization.CriticalNative
import dalvik.annotation.optimization.FastNative
import java.nio.ByteBuffer

external fun init(adder: Adder): ByteBuffer
external fun loopCall(n: Int, mode: Int): Long

external fun add(a: Int, b: Int): Int
@FastNative external fun addFast(a: Int, b: Int): Int
@CriticalNative external fun addCrit(a: Int, b: Int): Int

external fun strToK(n: Int, which: Int, mode: Int): Long
@FastNative external fun sUtfChars(s: String): Int
@FastNative external fun sCritical(s: String): Int
@FastNative external fun sChars(s: String): Int
@FastNative external fun sRegion(s: String): Int
@FastNative external fun sUtfRegion(s: String): Int

external fun bytesToK(n: Int, size: Int, mode: Int): Long
@FastNative external fun bRegion(b: ByteArray): Int
@FastNative external fun bCritical(b: ByteArray): Int
@FastNative external fun bElements(b: ByteArray): Int
@FastNative external fun dbbAddr(b: ByteBuffer): Int
@CriticalNative external fun tbTake(len: Int): Int

external fun sToK(n: Int, mode: Int): Long
@FastNative external fun sObjFromK(s: S): Int
external fun sFlat(a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, h: Boolean, i: Int, j: Int): Int
@FastNative external fun sFlatFast(a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, h: Boolean, i: Int, j: Int): Int
@CriticalNative external fun sFlatCrit(a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, h: Boolean, i: Int, j: Int): Int
@CriticalNative external fun sBufCrit(): Int
external fun mToK(n: Int, mode: Int): Long
@FastNative external fun mObjFromK(m: M): Int
@FastNative external fun mFlatFromK(name: String, tags: Array<String>, flag: Boolean, has: Boolean, score: Double): Int
@CriticalNative external fun mBufCrit(len: Int): Int
external fun sListToK(n: Int, mode: Int): Long
@FastNative external fun sListFromK(l: List<S>): Int
@FastNative external fun sArrFromK(a: Array<S>): Int
@CriticalNative external fun sListBufCrit(count: Int): Int

external fun closureHandle(): Long
external fun cInt(h: Long, x: Int): Int
@FastNative external fun cIntFast(h: Long, x: Int): Int
@CriticalNative external fun cIntCrit(h: Long, x: Int): Int
@CriticalNative external fun cRecCrit(h: Long, a: Int, b: Long, c: Boolean, d: Boolean, e: Boolean, f: Boolean, g: Boolean, hh: Boolean, i: Int, j: Int): Boolean
@FastNative external fun cRecObjFast(h: Long, s: S): Boolean
@CriticalNative external fun cRecBufCrit(h: Long): Boolean

@CriticalNative external fun complete(h: Long, v: Int)
external fun asyncLoop(n: Int, mode: Int): Long

external fun emit(h: Long, a: Int, b: Double)
@FastNative external fun emitFast(h: Long, a: Int, b: Double)
@CriticalNative external fun emitCrit(h: Long, a: Int, b: Double)
@FastNative external fun emitStrFast(h: Long, s: String)
@CriticalNative external fun emitBufCrit(h: Long, len: Int)

external fun refLoop(n: Int, mode: Int): Long
external fun refParallel(n: Int, mode: Int, threads: Int): Long
external fun ptrLoop(n: Int, mode: Int, buf: ByteBuffer): Long
external fun tbAddress(): Long
external fun setNm(bytes: Long, ints: Long)
@CriticalNative external fun nmTake(len: Int): Int
@CriticalNative external fun sNmCrit(): Int
external fun nmiLoop(n: Int): Long
