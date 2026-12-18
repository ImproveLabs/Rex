package dev.improve.rexc

import java.lang.invoke.VarHandle
import java.nio.ByteBuffer

/**
 * The base of every view `rexc_buffer::codegen` generates from a Rust layout: one accessor per field at
 * its fixed offset in [buffer], each a single aligned access of the field's width - the region
 * contract Rust relies on (DESIGN.md, "Buffers"). A view made from a buffer checks once that the buffer
 * holds its layout; nested views are made with their parent, unchecked, so no access allocates.
 */
abstract class RexcView protected constructor(
  @JvmField val buffer: RexcBuffer,
  /** The view's first byte in [buffer]. */
  @JvmField val base: Int,
  layout: String,
  bytes: Int,
  check: Boolean,
) {
  @JvmField protected val io: ByteBuffer = buffer.io

  init {
    if (check) buffer.bind(layout, bytes, base)
  }

  /** The byte offset of element [index] of [count], each [width] bytes; throws past the end. */
  protected fun element(index: Int, count: Int, width: Int): Int {
    if (index < 0 || index >= count) throw IndexOutOfBoundsException("index $index of $count")
    return index * width
  }

  // Acquire/Release for `sync` fields: the aligned plain access (one load or store of the word) with
  // VarHandle's static fences (Java 9; Android API 33+). Not VarHandle access methods: their
  // signature-polymorphic calls compile to plain varargs calls against android.jar, which ART rejects.
  protected fun acquireInt(at: Int): Int { val value = io.getInt(at); VarHandle.acquireFence(); return value }
  protected fun releaseInt(at: Int, value: Int) { VarHandle.releaseFence(); io.putInt(at, value) }
  protected fun acquireLong(at: Int): Long { val value = io.getLong(at); VarHandle.acquireFence(); return value }
  protected fun releaseLong(at: Int, value: Long) { VarHandle.releaseFence(); io.putLong(at, value) }
}

/** Layout texts as Rust writes them (`rexc_buffer::LayoutDesc::canonical`). */
object RexcLayouts {
  private class Parsed(val name: String, val size: String, val fields: List<Triple<String, String, String>>)

  private fun parse(text: String): List<Parsed> = text.split('+').filter { it.isNotEmpty() }.mapNotNull { part ->
    val open = part.indexOf('(')
    val close = part.indexOf(')')
    if (open < 0 || close < open) return@mapNotNull null
    val body = part.substring(close + 1).removePrefix("{").removeSuffix("}")
    val fields = ArrayList<Triple<String, String, String>>()
    var depth = 0
    var start = 0
    fun add(end: Int) {
      val field = body.substring(start, end)
      val colon = field.indexOf(':')
      val at = field.lastIndexOf('@')
      if (colon > 0 && at > colon) fields += Triple(field.substring(0, colon), field.substring(colon + 1, at), field.substring(at + 1))
    }
    for ((i, c) in body.withIndex()) {
      when (c) {
        '[' -> depth++
        ']' -> depth--
        ',' -> if (depth == 0) { add(i); start = i + 1 }
      }
    }
    if (start < body.length) add(body.length)
    Parsed(part.substring(0, open), part.substring(open + 1, close).substringBefore('/'), fields)
  }

  /** Where [theirs] (recorded by [side]) first differs from [ours], naming the layout and the field. */
  fun describeDrift(ours: String, theirs: String, side: String): String {
    val mine = parse(ours)
    val other = parse(theirs)
    val root = mine.firstOrNull() ?: return "the layout recorded by $side ($theirs) is not this view's ($ours)"
    val theirRoot = other.firstOrNull() ?: return "the layout recorded by $side ($theirs) is not this view's ($ours)"
    if (root.name != theirRoot.name) {
      return "the buffer holds a layout ${theirRoot.name} (recorded by $side), but this view is ${root.name}"
    }
    for (layout in mine) {
      val their = other.firstOrNull { it.name == layout.name } ?: return "layout ${layout.name}: missing on $side"
      for ((name, kind, offset) in layout.fields) {
        val match = their.fields.firstOrNull { it.first == name } ?: return "layout ${layout.name}: field '$name' is missing on $side"
        if (match.second != kind || match.third != offset) {
          return "layout ${layout.name}: field '$name' is $kind at $offset in this view but ${match.second} at ${match.third} on $side"
        }
      }
      their.fields.firstOrNull { f -> layout.fields.none { it.first == f.first } }?.let { (name, kind, offset) ->
        return "layout ${layout.name}: field '$name' ($kind at $offset) exists only on $side"
      }
      if (layout.size != their.size) return "layout ${layout.name}: it is ${layout.size} bytes in this view but ${their.size} on $side"
      if (layout.fields.map { it.first } != their.fields.map { it.first }) {
        return "layout ${layout.name}: its fields are declared in another order on $side"
      }
    }
    other.firstOrNull { o -> mine.none { it.name == o.name } }?.let { return "layout ${it.name}: exists only on $side" }
    return "the layout recorded by $side differs from this view's"
  }
}
