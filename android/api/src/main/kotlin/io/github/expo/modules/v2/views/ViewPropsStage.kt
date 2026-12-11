package io.github.expo.modules.v2.views

import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.views.ViewPropsStage.chunks
import io.github.expo.modules.v2.views.ViewPropsStage.put

/**
 * The props objects of every view, by handle, from the commit that builds them to the mount
 * that reads them.
 *
 * The committing thread [put]s the props object it built and sends the handle to the UI thread in the
 * raw props. The UI thread [get]s the object by that handle. Native code [release]s a handle when the
 * Fabric props that carry it are freed, so an object lives as long as those props.
 *
 * Each entry also keeps the handle its props were built on and the props that differ from those, so
 * a mount that has the base props needs no comparison.
 */
object ViewPropsStage {
  private const val GENERATION_MASK = 0xFFFFF

  /** How many slots share one chunk. */
  internal const val SLOTS_PER_CHUNK = 256

  private val lock = Any()

  private class Chunk(
    /** Where the chunk is in [chunks]; part of every handle it gives out. */
    val number: Int,
    firstGeneration: Int,
  ) {
    val values = arrayOfNulls<Entry>(SLOTS_PER_CHUNK)
    val generations = IntArray(SLOTS_PER_CHUNK) { firstGeneration }

    /** The free slots' indices, as a stack: `free[0, freeCount)`. Popped from the back, so from index 0 up. */
    val free = IntArray(SLOTS_PER_CHUNK) { SLOTS_PER_CHUNK - 1 - it }
    var freeCount = SLOTS_PER_CHUNK

    /** Neighbours in the list of chunks with both taken and free slots; [next] also links the spares. */
    var prev: Chunk? = null
    var next: Chunk? = null
  }

  /** The live chunks by number, the spare included; null where a chunk was freed. */
  private var chunks = arrayOfNulls<Chunk>(4)

  /** By chunk number: the generation a new chunk of that number starts at. */
  private var firstGenerations = IntArray(4)

  /** The chunks to take a slot from first, so the others can fill up or empty out. */
  private var partial: Chunk? = null

  /**
   * At most this many chunks with no slot taken are kept rather than freed.
   */
  internal const val MAX_SPARE_CHUNKS = 4

  /**
   * Chunks with no slot taken, kept rather than freed, so views coming and going do not make and
   * free chunks each time. A stack linked through [Chunk.next].
   */
  private var spare: Chunk? = null
  private var spareCount = 0

  private var used = 0

  /** One kept props object. */
  internal class Entry(
    val props: Any,
    /** The handle [props] were built on, or -1 when unknown. */
    val base: Long,
    /** The props that differ from those of [base], for a view of up to 64 props. */
    private val small: Long,
    /** The props that differ from those of [base], for a view of more props; null when [small] holds them. */
    private val large: LongArray?,
    /** Whether the changed props are known. */
    val hasChanged: Boolean,
  ) {
    /** The props that differ from those of [base], as a new mask for a view of [size] props. */
    fun changedMask(size: Int): PropsMask =
      PropsMask(size).also { mask ->
        if (large != null) {
          large.copyInto(mask.words)
        } else {
          mask.words[0] = small
        }
      }
  }

  /** Keeps [props] until [release], and returns its handle. */
  fun put(props: Any): Long = put(Entry(props, -1L, 0L, null, false))

  /** Keeps [props], built on [base], with the first [words] of [changed] the props it changed. */
  @PublishedApi
  internal fun put(
    props: Any,
    base: Long,
    changed: LongArray,
    words: Int
  ): Long =
    put(
      if (words == 1) {
        Entry(props, base, changed[0], null, true)
      } else {
        Entry(props, base, 0L, changed.copyOf(words), true)
      },
    )

  private fun put(entry: Entry): Long = synchronized(lock) {
    val chunk = partial ?: (popSpare() ?: newChunk()).also(::pushPartial)
    val index = chunk.free[--chunk.freeCount]
    if (chunk.freeCount == 0) {
      removePartial(chunk)
    }
    used++
    chunk.values[index] = entry
    val slot = chunk.number.toLong() * SLOTS_PER_CHUNK + index
    (chunk.generations[index].toLong() shl 32) or (slot + 1)
  }

  /** The props of [handle], or null once it is released. */
  fun get(handle: Long): Any? = entry(handle)?.props

  /** The entry of [handle], or null once it is released. */
  internal fun entry(handle: Long): Entry? = synchronized(lock) {
    val chunk = chunkOf(handle) ?: return null
    chunk.values[indexOf(handle)]
  }

  /** Drops the props of [handle]. A handle released already, or never put, is ignored. */
  fun release(handle: Long) = synchronized(lock) { releaseLocked(handle) }

  private fun releaseLocked(handle: Long) {
    val chunk = chunkOf(handle) ?: return
    val index = indexOf(handle)
    if (chunk.values[index] == null) {
      // A free slot: a handle never given out.
      return
    }
    chunk.values[index] = null
    chunk.generations[index] = (chunk.generations[index] + 1) and GENERATION_MASK
    chunk.free[chunk.freeCount++] = index
    used--

    when (chunk.freeCount) {
      1 -> {
        // It was full.
        pushPartial(chunk)
      }

      SLOTS_PER_CHUNK -> {
        // No handle finds an entry in it any more.
        removePartial(chunk)
        if (spareCount < MAX_SPARE_CHUNKS) {
          chunk.next = spare
          spare = chunk
          spareCount++
        } else {
          freeChunk(chunk)
        }
      }
    }
  }

  /** Drops the props of the [count] handles that [buf] holds next, each an `i64`, under one lock. */
  internal fun releaseFrom(buf: BinaryBuffer, count: Int) {
    if (count == 0) {
      return
    }

    synchronized(lock) {
      repeat(count) {
        releaseLocked(buf.getLong())
      }
    }
  }

  /** How many props objects are kept. */
  val size: Int
    get() = synchronized(lock) { used }

  /** How many chunks are alive, the spares included. */
  internal val chunkCount: Int
    get() = synchronized(lock) { chunks.count { it != null } }

  /** The live chunk that [handle] points into, or null when the handle is stale or was never given out. */
  private fun chunkOf(handle: Long): Chunk? {
    val slot = (handle and 0xFFFFFFFFL) - 1
    if (slot < 0) {
      return null
    }
    val number = slot / SLOTS_PER_CHUNK
    if (number >= chunks.size) {
      return null
    }
    val chunk = chunks[number.toInt()] ?: return null
    return if (chunk.generations[indexOf(handle)] == (handle ushr 32).toInt()) {
      chunk
    } else {
      null
    }
  }

  private fun indexOf(handle: Long): Int = (((handle and 0xFFFFFFFFL) - 1) % SLOTS_PER_CHUNK).toInt()

  private fun newChunk(): Chunk {
    var number = chunks.indexOfFirst { it == null }
    if (number < 0) {
      number = chunks.size
      chunks = chunks.copyOf(number * 2)
      firstGenerations = firstGenerations.copyOf(number * 2)
    }
    return Chunk(number, firstGenerations[number]).also { chunks[number] = it }
  }

  private fun freeChunk(chunk: Chunk) {
    // Every handle the chunk gave out has a generation below that of its slot now.
    firstGenerations[chunk.number] = chunk.generations.max()
    chunks[chunk.number] = null
  }

  private fun popSpare(): Chunk? {
    val chunk = spare ?: return null
    spare = chunk.next
    chunk.next = null
    spareCount--
    return chunk
  }

  private fun pushPartial(chunk: Chunk) {
    chunk.prev = null
    chunk.next = partial
    partial?.prev = chunk
    partial = chunk
  }

  private fun removePartial(chunk: Chunk) {
    val prev = chunk.prev
    val next = chunk.next
    if (prev != null) {
      prev.next = next
    } else {
      partial = next
    }
    next?.prev = prev
    chunk.prev = null
    chunk.next = null
  }
}
