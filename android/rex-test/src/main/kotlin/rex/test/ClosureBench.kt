package rex.test

import dev.improve.rex.RexHost

/**
 * Kotlin calling a Rust closure through what a module holds: a lambda `(Int) -> Int` (boxed, the generic path),
 * a record in with a Boolean out, `(KeyEvent) -> Boolean`, and the primitive `fun interface`s `IntToInt`, `Action`
 * (nothing in or out) and `Ready` (a `Boolean` out), the slot path with nothing boxed; next to the floor, a static
 * native method `(I)I` into the same Rust library. Arguments start at 4096, outside the JVM's cache of small
 * `Integer`s, so a boxing path allocates on every call.
 */
object ClosureBench {
  class Handlers(
    val key: (KeyEvent) -> Boolean,
    val int: (Int) -> Int,
    val primitive: IntToInt,
    val action: Action,
    val ready: Ready,
  )

  fun install(host: RexHost): Handlers {
    RustKit.installBenchClosures(host)
    val module = host.instance("RexTest") as RexTestModule
    return Handlers(
      checkNotNull(module.keyHandler),
      checkNotNull(module.intHandler),
      checkNotNull(module.primitiveHandler),
      checkNotNull(module.actionHandler),
      checkNotNull(module.readyHandler),
    )
  }

  /**
   * Runs [iterations] calls of kind 0 (int lambda), 1 (key), 2 (raw native floor), 3 (`IntToInt`), 4 (`Action`) or
   * 5 (`Ready`).
   */
  fun loop(handlers: Handlers, kind: Int, iterations: Int): Long {
    var sink = 0L
    val event = KeyEvent(1, "k")
    when (kind) {
      0 -> for (i in 0 until iterations) sink += handlers.int(4096 + i)
      1 -> for (i in 0 until iterations) if (handlers.key(event)) sink++
      3 -> for (i in 0 until iterations) sink += handlers.primitive.invoke(4096 + i)
      4 -> for (i in 0 until iterations) handlers.action.run()
      5 -> for (i in 0 until iterations) if (handlers.ready.ready()) sink++
      else -> for (i in 0 until iterations) sink += RustKit.rawEcho(4096 + i)
    }
    return sink
  }

  fun run(handlers: Handlers, iterations: Int): String {
    val names = listOf(
      "int (Int)->Int", "key (KeyEvent)->Boolean", "floor static native (I)I", "primitive IntToInt",
      "primitive Action ()->Unit", "primitive Ready ()->Boolean",
    )
    return names.indices.joinToString(" ") { kind ->
      loop(handlers, kind, iterations / 10) // warm up
      val start = System.nanoTime()
      loop(handlers, kind, iterations)
      val ns = (System.nanoTime() - start).toDouble() / iterations
      "${names[kind]}=${"%.1f".format(ns)}ns"
    }
  }
}
