package rex.test

import dev.improve.rex.RexHost

/**
 * Kotlin calling a Rust closure through the plain lambda a module holds: a primitive
 * `(Int) -> Int`, and a record in with a Boolean out, `(KeyEvent) -> Boolean`; next to the floor,
 * a static native method `(I)I` into the same Rust library.
 */
object ClosureBench {
  class Handlers(val key: (KeyEvent) -> Boolean, val int: (Int) -> Int)

  fun install(host: RexHost): Handlers {
    RustKit.installBenchClosures(host)
    val module = host.instance("RexTest") as RexTestModule
    return Handlers(checkNotNull(module.keyHandler), checkNotNull(module.intHandler))
  }

  /** Nanoseconds per call for kind 0 (int), 1 (key), 2 (raw native floor). */
  fun loop(handlers: Handlers, kind: Int, iterations: Int): Long {
    var sink = 0L
    val event = KeyEvent(1, "k")
    when (kind) {
      0 -> for (i in 0 until iterations) sink += handlers.int(i)
      1 -> for (i in 0 until iterations) if (handlers.key(event)) sink++
      else -> for (i in 0 until iterations) sink += RustKit.rawEcho(i)
    }
    return sink
  }

  fun run(handlers: Handlers, iterations: Int): String {
    val names = listOf("int (Int)->Int", "key (KeyEvent)->Boolean", "floor static native (I)I")
    return names.indices.joinToString(" ") { kind ->
      loop(handlers, kind, iterations / 10) // warm up
      val start = System.nanoTime()
      loop(handlers, kind, iterations)
      val ns = (System.nanoTime() - start).toDouble() / iterations
      "${names[kind]}=${"%.1f".format(ns)}ns"
    }
  }
}
