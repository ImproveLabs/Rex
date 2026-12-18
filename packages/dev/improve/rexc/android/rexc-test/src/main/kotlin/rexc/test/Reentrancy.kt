package rexc.test

import dev.improve.rexc.RexcHost

/**
 * Two-level re-entrancy started by Kotlin, as a key event reaches a Rust key handler: Kotlin calls the Rust closure
 * the module stored; inside it Rust calls a `@Rexc` member; that member, on the same thread, makes Kotlin call the
 * same closure again; then both return. Once with a plain closure (`(KeyEvent) -> Boolean`) and once with a primitive
 * `fun interface` (`onPrimitive`'s `(Int) -> Int`, called with nothing boxed). The Rust half is `installReentrant` in the test kit.
 */
object Reentrancy {
  /**
   * Installs the handlers from Rust, calls them from Kotlin inside [on] (which runs its block on the thread to test:
   * the caller's, or the main thread on a device), and returns `thread=..|key=..|primitive=..|seen=..|threads=..`.
   */
  fun run(host: RexcHost, on: (() -> Unit) -> Unit): String {
    val module = host.instance("RexcTest") as RexcTestModule
    val handle = RustKit.installReentrant(host)
    try {
      var thread = ""
      var key: Boolean? = null
      var primitive: Int? = null
      on {
        thread = Thread.currentThread().name
        // key 1 -> pressKey(0) -> key 0; primitive 2 -> pressPrimitive(1) -> primitive 1 -> pressPrimitive(0) -> 0.
        key = checkNotNull(module.keyHandler).invoke(KeyEvent(1, "key 1"))
        primitive = checkNotNull(module.primitiveHandler).invoke(2)
      }
      return "thread=$thread|key=$key|primitive=$primitive|${RustKit.reentrantLog(handle)}"
    } finally {
      RustKit.dropReentrant(handle)
    }
  }

  /** What [run] returns when every level ran and returned, on one thread. */
  const val EXPECTED = "key=true|primitive=2|seen=key 1>key 0>primitive 2>primitive 1>primitive 0|threads=1"
}
