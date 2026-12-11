package io.github.expo.modules.v2.converters

/**
 * A growable `MutableList` over a primitive array, which is what a decoded list of doubles, ints,
 * longs or floats arrives as. Decoding copies the numbers in one block instead of boxing each one
 * into an `ArrayList`. An element is boxed when it is read.
 */
internal sealed class PrimitiveArrayList<E : Any>(
  initialSize: Int
) : AbstractMutableList<E>(), RandomAccess {
  final override var size: Int = initialSize
    private set

  /** The length of the backing array. */
  protected abstract val capacity: Int

  /** Boxes the element at [index] of the backing array. */
  protected abstract fun box(index: Int): Any

  protected abstract fun store(index: Int, element: E)

  protected abstract fun grow(newCapacity: Int)

  /** Moves [count] elements of the backing array from [from] to [to]. */
  protected abstract fun move(from: Int, to: Int, count: Int)

  // `box` returns `Any`, not `E`: a `Double`-typed result would be unboxed and boxed again on the way
  // out of a generic override.
  final override fun get(index: Int): E {
    checkIndex(index)
    @Suppress("UNCHECKED_CAST")
    return box(index) as E
  }

  final override fun set(index: Int, element: E): E {
    checkIndex(index)
    @Suppress("UNCHECKED_CAST")
    val old = box(index) as E
    store(index, element)
    return old
  }

  final override fun add(index: Int, element: E) {
    if (index !in 0..size) {
      throw IndexOutOfBoundsException("Index: $index, size: $size")
    }

    if (size == capacity) {
      grow(maxOf(4, size * 2))
    }

    move(index, index + 1, size - index)
    store(index, element)
    size++
    modCount++
  }

  final override fun removeAt(index: Int): E {
    checkIndex(index)
    @Suppress("UNCHECKED_CAST")
    val old = box(index) as E
    move(index + 1, index, size - index - 1)
    size--
    modCount++
    return old
  }

  final override fun clear() {
    size = 0
    modCount++
  }

  final override fun iterator(): MutableIterator<E> = Itr()

  private inner class Itr : MutableIterator<E> {
    private var cursor = 0
    private var last = -1
    private var expectedModCount = modCount

    override fun hasNext(): Boolean = cursor < size

    override fun next(): E {
      if (modCount != expectedModCount) {
        throw ConcurrentModificationException()
      }

      val index = cursor
      if (index >= size) {
        throw NoSuchElementException()
      }

      cursor = index + 1
      last = index
      @Suppress("UNCHECKED_CAST")
      return box(index) as E
    }

    override fun remove() {
      check(last >= 0) { "next() was not called, or remove() was already called after it" }

      if (modCount != expectedModCount) {
        throw ConcurrentModificationException()
      }

      removeAt(last)
      cursor = last
      last = -1
      expectedModCount = modCount
    }
  }

  private fun checkIndex(index: Int) {
    if (index !in indices) {
      throw IndexOutOfBoundsException("Index: $index, size: $size")
    }
  }
}

internal class DoubleArrayList(
  private var values: DoubleArray
) : PrimitiveArrayList<Double>(values.size) {
  override val capacity: Int get() = values.size

  override fun box(index: Int): Any = values[index]

  override fun store(index: Int, element: Double) {
    values[index] = element
  }

  override fun grow(newCapacity: Int) {
    values = values.copyOf(newCapacity)
  }

  override fun move(from: Int, to: Int, count: Int) {
    values.copyInto(values, to, from, from + count)
  }

  /** The elements, for a bulk write. The backing array itself when it has no spare room. */
  fun primitiveValues(): DoubleArray = if (size == values.size) {
    values
  } else {
    values.copyOf(size)
  }
}

internal class FloatArrayList(
  private var values: FloatArray
) : PrimitiveArrayList<Float>(values.size) {
  override val capacity: Int get() = values.size

  override fun box(index: Int): Any = values[index]

  override fun store(index: Int, element: Float) {
    values[index] = element
  }

  override fun grow(newCapacity: Int) {
    values = values.copyOf(newCapacity)
  }

  override fun move(from: Int, to: Int, count: Int) {
    values.copyInto(values, to, from, from + count)
  }

  /** The elements, for a bulk write. The backing array itself when it has no spare room. */
  fun primitiveValues(): FloatArray = if (size == values.size) {
    values
  } else {
    values.copyOf(size)
  }
}

internal class IntArrayList(
  private var values: IntArray
) : PrimitiveArrayList<Int>(values.size) {
  override val capacity: Int get() = values.size

  override fun box(index: Int): Any = values[index]

  override fun store(index: Int, element: Int) {
    values[index] = element
  }

  override fun grow(newCapacity: Int) {
    values = values.copyOf(newCapacity)
  }

  override fun move(from: Int, to: Int, count: Int) {
    values.copyInto(values, to, from, from + count)
  }

  /** The elements, for a bulk write. The backing array itself when it has no spare room. */
  fun primitiveValues(): IntArray = if (size == values.size) {
    values
  } else {
    values.copyOf(size)
  }
}

internal class LongArrayList(
  private var values: LongArray
) : PrimitiveArrayList<Long>(values.size) {
  override val capacity: Int get() = values.size

  override fun box(index: Int): Any = values[index]

  override fun store(index: Int, element: Long) {
    values[index] = element
  }

  override fun grow(newCapacity: Int) {
    values = values.copyOf(newCapacity)
  }

  override fun move(from: Int, to: Int, count: Int) {
    values.copyInto(values, to, from, from + count)
  }

  /** The elements, for a bulk write. The backing array itself when it has no spare room. */
  fun primitiveValues(): LongArray = if (size == values.size) {
    values
  } else {
    values.copyOf(size)
  }
}
