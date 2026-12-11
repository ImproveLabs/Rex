package io.github.expo.modules.v2.views

/**
 * A set of a view's props, one bit for each prop index, for views of up to
 * [ViewPropsDecoder.MAX_PROPS] props.
 */
class PropsMask(
  /** How many props the mask covers. */
  val size: Int,
) {
  @PublishedApi
  internal val words = LongArray((size + 63) ushr 6)

  operator fun contains(index: Int): Boolean {
    return words[index ushr 6] and (1L shl index) != 0L
  }

  fun set(index: Int) {
    val w = index ushr 6
    words[w] = words[w] or (1L shl index)
  }

  val isEmpty: Boolean
    get() {
      for (word in words) {
        if (word != 0L) {
          return false
        }
      }
      return true
    }

  /** How many props are in the set. */
  val count: Int
    get() = words.sumOf { java.lang.Long.bitCount(it) }

  /** The first index at or after [from] in the set, or -1. */
  fun nextSetBit(from: Int): Int {
    return nextSetBit(words, words.size, from)
  }

  /** Calls [action] with each index in the set, in increasing order. */
  inline fun forEach(action: (index: Int) -> Unit) {
    for (w in words.indices) {
      var word = words[w]
      while (word != 0L) {
        action((w shl 6) + java.lang.Long.numberOfTrailingZeros(word))
        word = word and (word - 1)
      }
    }
  }

  override fun equals(other: Any?): Boolean =
    other is PropsMask && other.size == size && other.words.contentEquals(words)

  override fun hashCode(): Int = words.contentHashCode()

  override fun toString(): String = buildList<Int> { this@PropsMask.forEach { add(it) } }.toString()

  companion object {
    /** Every prop of a view of [size] props. */
    fun all(size: Int): PropsMask =
      PropsMask(size).also { mask ->
        for (w in mask.words.indices) {
          val bits = size - (w shl 6)
          mask.words[w] = if (bits >= 64) -1L else (1L shl bits) - 1
        }
      }

    /** The first index at or after [from] whose bit is set in the first [wordCount] of [words], or -1. */
    internal fun nextSetBit(
      words: LongArray,
      wordCount: Int,
      from: Int,
    ): Int {
      var w = from ushr 6
      if (w >= wordCount) return -1
      var word = words[w] and (-1L shl from)
      while (true) {
        if (word != 0L) return (w shl 6) + java.lang.Long.numberOfTrailingZeros(word)
        if (++w == wordCount) return -1
        word = words[w]
      }
    }
  }
}
