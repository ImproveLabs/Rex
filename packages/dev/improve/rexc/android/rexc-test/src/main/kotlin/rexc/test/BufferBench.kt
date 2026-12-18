package rexc.test

import java.nio.ByteBuffer
import java.nio.ByteOrder
import dev.improve.rexc.RexcHost
import rexc.test.buffers.FrameView

/**
 * Rexc buffer benchmarks from Kotlin's side, for the JVM (BufferBenchmarkTest) and ART
 * (BufferArtBenchmarkTest): each series is a block of `n` operations; [run] times rounds of them,
 * interleaved, and reports median and min ns per operation.
 */
object BufferBench {
  class Series(val name: String, val body: (Int) -> Unit) {
    val nanos = ArrayList<Double>()
    val median: Double get() = nanos.sorted().let { if (it.size % 2 == 1) it[it.size / 2] else (it[it.size / 2 - 1] + it[it.size / 2]) / 2 }
    val min: Double get() = nanos.min()
    fun line() = "%-46s median %9.2f ns  min %9.2f ns  rounds %d".format(name, median, min, nanos.size)
  }

  // Byte offsets in the frame of the 28 float inputs of its wrist record (window, point, aim, hand, head, limit).
  private val WRIST_FLOATS = IntArray(28) { k ->
    8 + when {
      k < 7 -> 16 + 4 * k
      k < 10 -> 44 + 4 * (k - 7)
      k < 17 -> 56 + 4 * (k - 10)
      k < 24 -> 84 + 4 * (k - 17)
      k < 27 -> 112 + 4 * (k - 24)
      else -> 124
    }
  }

  private fun wristSnapFloats(w: rexc.test.buffers.WristView.Snapshot): Float =
    w.window.tx + w.window.ty + w.window.tz + w.window.qx + w.window.qy + w.window.qz + w.window.qw +
      w.point.x + w.point.y + w.point.z +
      w.aim.tx + w.aim.ty + w.aim.tz + w.aim.qx + w.aim.qy + w.aim.qz + w.aim.qw +
      w.hand.tx + w.hand.ty + w.hand.tz + w.hand.qx + w.hand.qy + w.hand.qz + w.hand.qw +
      w.head.x + w.head.y + w.head.z + w.limit

  private fun wristFloats(w: rexc.test.buffers.WristView): Float =
    w.window.tx + w.window.ty + w.window.tz + w.window.qx + w.window.qy + w.window.qz + w.window.qw +
      w.point.x + w.point.y + w.point.z +
      w.aim.tx + w.aim.ty + w.aim.tz + w.aim.qx + w.aim.qy + w.aim.qz + w.aim.qw +
      w.hand.tx + w.hand.ty + w.hand.tz + w.hand.qx + w.hand.qy + w.hand.qz + w.hand.qw +
      w.head.x + w.head.y + w.head.z + w.limit

  @Volatile private var sinkFloat = 0f
  @Volatile private var sinkInt = 0

  /** The Kotlin-side series; [noCall] adds the no-call round trip (needs VarHandles: API 33 on ART). */
  fun series(host: RexcHost, noCall: Boolean): Pair<List<Series>, () -> Unit> {
    val view = FrameView.allocate()
    val limit = view.wrist
    val bare: ByteBuffer = ByteBuffer.allocateDirect(FrameView.BYTES).order(ByteOrder.LITTLE_ENDIAN)
    val array = FloatArray(160)
    val handle = BufferKit.bind(host, view.buffer)
    val copyHandle = BufferKit.bind(host, FrameView.allocate().buffer)
    val packet = ByteArray(FrameView.BYTES)
    val noCallView = FrameView.allocate()
    val io: ByteBuffer = view.buffer.io
    val floats = io.duplicate().order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
    val copy = FloatArray(FrameView.BYTES / 4)
    val snap = view.snapshot(check = true).load()
    val snapUnchecked = view.snapshot(check = false).load()
    val responder = if (noCall) BufferKit.startResponder(host, noCallView.buffer) else 0L
    var tick = 1
    var noCallTick = 0
    val all = mutableListOf(
      Series("kotlin view field set+get (wrist.limit)") { n ->
        var s = 0f
        for (i in 0 until n) { limit.limit = i.toFloat(); s += limit.limit }
        sinkFloat = s
      },
      Series("floor: bare ByteBuffer putFloat+getFloat") { n ->
        var s = 0f
        for (i in 0 until n) { bare.putFloat(132, i.toFloat()); s += bare.getFloat(132) }
        sinkFloat = s
      },
      Series("floor: FloatArray set+get") { n ->
        var s = 0f
        for (i in 0 until n) { array[33] = i.toFloat(); s += array[33] }
        sinkFloat = s
      },
      // A frame's reads: 196 float fields (the 28 input floats of a WRIST_ record, 7 times), each way.
      Series("frame of 196 float reads: generated views") { n ->
        val w = view.wrist
        var s = 0f
        repeat(n) { repeat(7) { s += wristFloats(w) } }
        sinkFloat = s
      },
      Series("frame of 196 float reads: ByteBuffer.getFloat") { n ->
        var s = 0f
        repeat(n) { repeat(7) { for (k in 0 until 28) s += io.getFloat(WRIST_FLOATS[k]) } }
        sinkFloat = s
      },
      Series("frame of 196 float reads: asFloatBuffer().get(i)") { n ->
        var s = 0f
        repeat(n) { repeat(7) { for (k in 0 until 28) s += floats.get(WRIST_FLOATS[k] shr 2) } }
        sinkFloat = s
      },
      Series("frame of 196 float reads: bulk get(FloatArray) + array") { n ->
        var s = 0f
        repeat(n) {
          floats.position(0)
          floats.get(copy, 0, copy.size) // one 640-byte copy per frame, no allocation
          repeat(7) { for (k in 0 until 28) s += copy[WRIST_FLOATS[k] shr 2] }
        }
        sinkFloat = s
      },
      Series("frame of 196 float reads: snapshot load + accessors") { n ->
        val w = snapUnchecked.wrist
        var s = 0f
        repeat(n) { snapUnchecked.load(); repeat(7) { s += wristSnapFloats(w) } }
        sinkFloat = s
      },
      // The same record read once (28 distinct floats): nothing for a compiler to share between repeats.
      Series("record of 28 float reads: generated views") { n ->
        val w = view.wrist
        var s = 0f
        repeat(n) { s += wristFloats(w) }
        sinkFloat = s
      },
      Series("record of 28 float reads: snapshot load + accessors") { n ->
        val w = snapUnchecked.wrist
        var s = 0f
        repeat(n) { snapUnchecked.load(); s += wristSnapFloats(w) }
        sinkFloat = s
      },
      Series("floor: frame of 196 FloatArray reads") { n ->
        var s = 0f
        repeat(n) { repeat(7) { for (k in 0 until 28) s += copy[WRIST_FLOATS[k] shr 2] } }
        sinkFloat = s
      },
      Series("kotlin-driven frame: write+step(JNI)+check") { n ->
        var errors = 0
        repeat(n) {
          FrameInput.write(view, tick); view.seq = tick
          BufferKit.step(handle)
          if (FrameInput.problem(view, tick) != null) errors++
          tick++
        }
        sinkInt = errors
      },
      Series("snapshot frame: write+commit+step(JNI)+load+check") { n ->
        var errors = 0
        snap.load() // other series ran on this buffer since
        repeat(n) {
          FrameInput.write(snap, tick); snap.commit(); view.seq = tick
          BufferKit.step(handle)
          snap.load()
          if (FrameInput.problem(snap, tick) != null) errors++
          tick++
        }
        sinkInt = errors
      },
      Series("snapshot frame, checks off: write+commit+step+load+check") { n ->
        var errors = 0
        snapUnchecked.load()
        repeat(n) {
          FrameInput.write(snapUnchecked, tick); snapUnchecked.commit(); view.seq = tick
          BufferKit.step(handle)
          snapUnchecked.load()
          if (FrameInput.problem(snapUnchecked, tick) != null) errors++
          tick++
        }
        sinkInt = errors
      },
      Series("kotlin-driven frame: write+step(JNI)") { n ->
        repeat(n) { FrameInput.write(view, tick); view.seq = tick; BufferKit.step(handle); tick++ }
      },
      Series("copying frame: write+copy in+step+copy out") { n ->
        repeat(n) {
          FrameInput.write(view, tick); view.seq = tick
          view.buffer.io.duplicate().get(packet) // what a packet copy would cost Kotlin
          sinkInt = BufferKit.stepCopy(copyHandle, packet)
          tick++
        }
      },
      Series("floor: static external fun (I)I") { n ->
        var s = 0
        for (i in 0 until n) s += RustKit.rawEcho(i)
        sinkInt = s
      },
    )
    // Break-even sweep: N float reads (or writes) of one record per frame, direct (what a view compiles to:
    // ByteBuffer absolute access) against a snapshot (load + N array reads; N array writes + commit).
    val rs = snapUnchecked.snapshot
    for (count in intArrayOf(4, 8, 16, 24, 32, 48, 64, 128)) {
      all += Series("sweep reads $count: direct (view)") { n ->
        var s = 0f
        repeat(n) { for (k in 0 until count) s += io.getFloat(WRIST_FLOATS[k % 28]) }
        sinkFloat = s
      }
      all += Series("sweep reads $count: snapshot load + reads") { n ->
        var s = 0f
        repeat(n) { rs.load(); for (k in 0 until count) s += rs.f32(WRIST_FLOATS[k % 28]) }
        sinkFloat = s
      }
      all += Series("sweep writes $count: direct (view)") { n ->
        repeat(n) { i -> for (k in 0 until count) io.putFloat(WRIST_FLOATS[k % 28], (i + k).toFloat()) }
      }
      all += Series("sweep writes $count: snapshot writes + commit") { n ->
        repeat(n) { i -> for (k in 0 until count) rs.setF32(WRIST_FLOATS[k % 28], (i + k).toFloat()); rs.commit() }
      }
    }
    if (noCall) {
      all += Series("no-call frame round trip (seq/ack, Rust thread)") { n ->
        repeat(n) {
          noCallTick++
          FrameInput.write(noCallView, noCallTick)
          noCallView.setSeqRelease(noCallTick)
          while (noCallView.ackAcquire() != noCallTick) Thread.onSpinWait()
        }
      }
      // Pipelined: Kotlin publishes frame N and goes on, waiting only if frame N-1 is still unanswered (one
      // frame in flight): what Kotlin pays per frame when Rust works on its own thread.
      all += Series("no-call pipelined (one frame in flight)") { n ->
        repeat(n) {
          noCallTick++
          while (noCallView.ackAcquire() < noCallTick - 1) Thread.onSpinWait()
          FrameInput.write(noCallView, noCallTick)
          noCallView.setSeqRelease(noCallTick)
        }
        while (noCallView.ackAcquire() != noCallTick) Thread.onSpinWait()
      }
    }
    val close = {
      BufferKit.unbind(handle)
      BufferKit.unbind(copyHandle)
      if (responder != 0L) BufferKit.stopResponder(responder)
    }
    return all to close
  }

  /** Warms each series, then times [rounds] interleaved rounds of [calls] operations. */
  fun run(all: List<Series>, rounds: Int, calls: Int, clock: () -> Long = System::nanoTime) {
    all.forEach { it.body(calls / 5) }
    repeat(rounds) {
      for (series in all) {
        val start = clock()
        series.body(calls)
        series.nanos += (clock() - start).toDouble() / calls
      }
    }
  }
}

/** Rust's side (`buffers::bench`) over [rounds] rounds: one line per metric with its median and min. */
fun BufferBench.rustLines(host: RexcHost, rounds: Int, iterations: Int): List<String> {
  val values = LinkedHashMap<String, MutableList<Double>>()
  repeat(rounds) {
    BufferKit.bench(host, iterations).forEach { (key, value) -> values.getOrPut(key) { ArrayList() } += value.toDouble() }
  }
  return values.map { (key, list) ->
    val sorted = list.sorted()
    "%-46s median %9.2f ns  min %9.2f ns  rounds %d".format("rust $key", sorted[sorted.size / 2], sorted.first(), sorted.size)
  }
}
