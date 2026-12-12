package io.github.expo.modules.v2.converters

import dev.improve.rex.RexRefs
import dev.improve.rex.RexSharedRef
import io.github.expo.modules.v2.sharedobjects.SharedClassId
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.types.CppType
import io.github.expo.modules.v2.types.TypeCodesWriter
import io.github.expo.kolibri.binary.BinaryBuffer

internal class SharedRefConverter(
  private val classId: SharedClassId,
  private val refClass: Class<*>,
  isNullable: Boolean,
) : TypeConverter<SharedRef<*>>(isNullable) {
  override val kind: CppType get() = CppType.SHARED_OBJECT

  override fun writeTypeParameters(out: TypeCodesWriter) {
    out.add(classId.value)
  }

  override val isPassthrough: Boolean get() = false

  override fun fromJni(value: Any?): SharedRef<*>? =
    handleNullable(value) { bridgeValue ->
      val ref = bridgeValue as SharedRef<*>
      checkCarries(ref.ref, ref)
      ref
    }

  override fun toJni(value: SharedRef<*>?): Any? = value

  // Rex: JavaScript never takes a shared object through the buffer, but Rust does, for a closure's argument or result
  // and an event's payload: the carried object's handle (DESIGN.md, "Platform objects"). Written handles are lent for
  // the call; read ones were given by Rust and are adopted.
  override fun writeToBuffer(buf: BinaryBuffer, value: SharedRef<*>?) {
    buf.writePresent(value) { putLong(RexRefs.lend(it.ref)) }
  }

  override fun readFromBuffer(buf: BinaryBuffer): SharedRef<*>? =
    buf.readPresent {
      val ref = RexRefs.take(getLong())
      checkCarries(ref, null)
      RexSharedRef(ref)
    }

  private fun checkCarries(ref: Any, wrapper: SharedRef<*>?) {
    if (!refClass.isInstance(ref)) {
      throw IllegalArgumentException(
        "Expected a SharedRef<${refClass.simpleName}>, got ${wrapper?.javaClass?.simpleName ?: "one"} " +
          "carrying a ${ref.javaClass.simpleName}",
      )
    }
  }
}
