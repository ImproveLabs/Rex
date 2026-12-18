package dev.improve.rexc

import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.records.Record
import io.github.expo.modules.v2.records.codecFor
import io.github.expo.modules.v2.records.writers.BufferRecordWriter
import java.nio.BufferOverflowException

/** The fields of a declared exception, encoded with the same codecs as a record. */
interface RexcErrorFields {
  fun rexcErrorFields(): ByteArray

  companion object {
    inline fun <reified T : Record> encode(value: T): ByteArray =
      encodeRecord(value, T::class.java)

    @PublishedApi
    internal fun <T : Record> encodeRecord(value: T, type: Class<T>): ByteArray {
      val codec = codecFor(type)
      var capacity = 256
      while (true) {
        val buffer = BinaryBuffer.allocate(capacity)
        try {
          codec.encode(value, BufferRecordWriter(buffer))
          val length = buffer.position
          buffer.position = 0
          return buffer.getBytes(length)
        } catch (_: BufferOverflowException) {
          capacity = Math.multiplyExact(capacity, 2)
        }
      }
    }
  }
}

internal fun Throwable.rexcFields(): ByteArray? =
  (this as? RexcErrorFields)?.let { fields ->
    // Keep the original exception when a field's value fails conversion.
    try {
      fields.rexcErrorFields()
    } catch (_: Exception) {
      null
    }
  }
