package rex.test

/**
 * Primitive `fun interface`s: a parameter of one of these types crosses as a function, and a Rust closure behind it
 * is called with nothing boxed (`SlotFunction`). A Kotlin lambda converts to one as to any `fun interface`.
 */
fun interface IntToInt {
  fun invoke(value: Int): Int
}

/** Every primitive kind in, one out: the slot encoding of each. */
fun interface Mix {
  fun invoke(a: Int, b: Long, c: Float, d: Double, e: Boolean): Double
}

/** Nothing in, nothing out. */
fun interface Action {
  fun run()
}

/** A `Float` and a `Boolean` out of a `Long`. */
fun interface FloatOf {
  fun of(value: Long): Float
}

fun interface Test {
  fun test(value: Double): Boolean
}

/** Nothing in, a `Boolean` out: a poll or a predicate. */
fun interface Ready {
  fun ready(): Boolean
}
