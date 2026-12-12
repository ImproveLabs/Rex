package io.github.expo.modules.v2.converters

import dev.improve.rex.RexBuffer
import dev.improve.rex.RexRefs
import io.github.expo.modules.v2.sharedobjects.SharedClassId
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.types.CppType
import io.github.expo.modules.v2.types.TypeCodesWriter
import io.github.expo.kolibri.binary.BinaryBuffer

internal class SharedObjectConverter(
  private val classId: SharedClassId,
  private val sharedClass: Class<out SharedObject>,
  isNullable: Boolean,
) : TypeConverter<SharedObject>(isNullable) {
  override val kind: CppType get() = CppType.SHARED_OBJECT

  override fun writeTypeParameters(out: TypeCodesWriter) {
    out.add(classId.value)
  }

  override val isPassthrough: Boolean get() = true

  override fun fromJni(value: Any?): SharedObject? =
    handleNullable(value) { it as SharedObject }

  override fun toJni(value: SharedObject?): Any? = value

  // Rex: a RexBuffer crosses the binary buffer to Rust only as an async member's result: its handle, lent until Rust
  // has read the result (RexCalls.resolve), of which Rust takes a reference of its own (DESIGN.md, "Buffers").
  override fun writeToBuffer(buf: BinaryBuffer, value: SharedObject?) {
    if (sharedClass == RexBuffer::class.java) {
      buf.writePresent(value) { putLong(RexRefs.lend(it)) }
      return
    }
    error("No typed encoding for a shared object (${sharedClass.name})")
  }

  override fun readFromBuffer(buf: BinaryBuffer): SharedObject? {
    error("No typed decoding for a shared object (${sharedClass.name})")
  }
}
