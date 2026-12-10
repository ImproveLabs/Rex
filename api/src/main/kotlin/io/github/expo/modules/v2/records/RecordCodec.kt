package io.github.expo.modules.v2.records

import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.records.readers.MapRecordReader
import io.github.expo.modules.v2.records.writers.MapRecordWriter
import io.github.expo.modules.v2.records.readers.RecordReader
import io.github.expo.modules.v2.records.writers.RecordWriter

interface RecordCodec<T : Record> {
  val recordClass: Class<T>
  val schema: RecordSchema
  fun encode(value: T, writer: RecordWriter)
  fun decode(reader: RecordReader): T

  fun toMap(value: T): Map<String, Any?> {
    val writer = MapRecordWriter(ExpoTypes.recordTypeOf(this))
    return writer.encode(value)
  }

  fun fromMap(map: Map<String, Any?>): T =
    decode(MapRecordReader(ExpoTypes.recordTypeOf(this), map))
}
