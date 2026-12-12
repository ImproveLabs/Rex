package io.github.expo.modules.v2.types

import io.github.expo.modules.v2.converters.BooleanArrayConverter
import io.github.expo.modules.v2.converters.BooleanConverter
import io.github.expo.modules.v2.converters.ByteArrayConverter
import io.github.expo.modules.v2.converters.DoubleArrayConverter
import io.github.expo.modules.v2.converters.DoubleConverter
import io.github.expo.modules.v2.converters.PrimitiveLambda
import io.github.expo.modules.v2.converters.FloatArrayConverter
import io.github.expo.modules.v2.converters.FloatConverter
import io.github.expo.modules.v2.converters.FunctionConverter
import io.github.expo.modules.v2.converters.IntArrayConverter
import io.github.expo.modules.v2.converters.IntConverter
import io.github.expo.modules.v2.converters.LongArrayConverter
import io.github.expo.modules.v2.converters.LongConverter
import io.github.expo.modules.v2.converters.TypeConverter
import io.github.expo.modules.v2.converters.selectConverter

sealed interface TypeDescriptor {
  val converter: TypeConverter<*>

  override fun toString(): String

  sealed interface Primitive : TypeDescriptor {
    val cppType: CppType
  }

  object Int : Primitive {
    override val cppType: CppType
      get() = CppType.INT

    override val converter =
      selectConverter(::IntConverter)

    override fun toString(): String = cppType.toString()
  }

  object Bool : Primitive {
    override val cppType: CppType
      get() = CppType.BOOLEAN

    override val converter =
      selectConverter(::BooleanConverter)

    override fun toString(): String = cppType.toString()
  }

  object Long : Primitive {
    override val cppType: CppType
      get() = CppType.LONG

    override val converter =
      selectConverter(::LongConverter)

    override fun toString(): String = cppType.toString()
  }

  object Float : Primitive {
    override val cppType: CppType
      get() = CppType.FLOAT

    override val converter =
      selectConverter(::FloatConverter)

    override fun toString(): String = cppType.toString()
  }

  object Double : Primitive {
    override val cppType: CppType
      get() = CppType.DOUBLE

    override val converter =
      selectConverter(::DoubleConverter)

    override fun toString(): String = cppType.toString()
  }

  sealed interface ObjectLike : TypeDescriptor

  sealed interface PrimitiveArray : ObjectLike {
    val cppType: CppType
    val isNullable: Boolean
  }

  class BooleanArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.BOOLEAN_ARRAY

    override val converter =
      selectConverter(isNullable, ::BooleanArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class IntArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.INT_ARRAY

    override val converter =
      selectConverter(isNullable, ::IntArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class LongArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.LONG_ARRAY

    override val converter =
      selectConverter(isNullable, ::LongArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class FloatArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.FLOAT_ARRAY

    override val converter =
      selectConverter(isNullable, ::FloatArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class DoubleArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.DOUBLE_ARRAY

    override val converter =
      selectConverter(isNullable, ::DoubleArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class ByteArray(override val isNullable: Boolean) : PrimitiveArray {
    override val cppType: CppType get() = CppType.BYTE_ARRAY

    override val converter =
      selectConverter(isNullable, ::ByteArrayConverter)

    override fun toString(): String = cppType.toString().nullableSuffix(isNullable)
  }

  class Simple private constructor(
    val javaClass: Class<*>,
    val isNullable: Boolean,
    private val factory: SimpleConverterFactory?,
    converter: TypeConverter<*>?,
  ) : ObjectLike {
    constructor(javaClass: Class<*>, isNullable: Boolean) :
      this(javaClass, isNullable, TypeConverterRegistry.SimpleLookup, null)

    /** A class whose converter waits until first use: an enum, a shared object, a record... */
    constructor(javaClass: Class<*>, isNullable: Boolean, factory: SimpleConverterFactory) :
      this(javaClass, isNullable, factory, null)

    /** A leaf type, whose converter is ready at once - see `LeafConverters.kt`. */
    constructor(javaClass: Class<*>, isNullable: Boolean, converter: TypeConverter<*>) :
      this(javaClass, isNullable, null, converter)

    @Volatile
    private var resolved: TypeConverter<*>? = converter

    override val converter: TypeConverter<*>
      get() = resolved ?: resolve()

    private fun resolve(): TypeConverter<*> =
      checkNotNull(factory).create(this).also { resolved = it }

    override fun toString(): String = javaClass.simpleName.nullableSuffix(isNullable)

    operator fun component1(): Class<*> = javaClass
    operator fun component2(): Boolean = isNullable
  }

  /** A generic class and its type arguments. [factory] works as it does for [Simple]. */
  class Parametrized(
    val javaClass: Class<*>,
    val isNullable: Boolean,
    val params: Array<out ObjectLike>,
    private val factory: ParametrizedConverterFactory,
  ) : ObjectLike {
    constructor(javaClass: Class<*>, isNullable: Boolean, params: Array<out ObjectLike>) :
      this(javaClass, isNullable, params, TypeConverterRegistry.ParametrizedLookup)

    @Volatile
    private var resolved: TypeConverter<*>? = null

    override val converter: TypeConverter<*>
      get() = resolved ?: resolve()

    private fun resolve(): TypeConverter<*> = factory.create(this).also { resolved = it }

    override fun toString(): String =
      javaClass.simpleName +
        params.joinToString(", ", "<", ">").nullableSuffix(isNullable)

    operator fun component1(): Class<*> = javaClass
    operator fun component2(): Boolean = isNullable
    operator fun component3(): Array<out ObjectLike> = params
  }

  /**
   * A Kotlin lambda a JavaScript function stands behind: `(A, B) -> R`, or `suspend (A, B) -> R`
   * to wait for the JS thread without blocking. A promise the function returns is awaited, unless
   * [returns] is a `Promise<T>`. It only ever crosses inbound.
   *
   * Parameters and the return type are described as boxed values, because that is how they appear
   * in a lambda's JVM signature.
   */
  class Function(
    val params: Array<out ObjectLike>,
    val returns: ObjectLike,
    val isSuspend: Boolean,
    val isNullable: Boolean,
    /**
     * For a primitive `fun interface` parameter (the compiler plugin's): its shape and the factory of its object,
     * which calls with nothing boxed. Null for a lambda type.
     */
    val primitive: PrimitiveLambda? = null,
    /**
     * For any other `fun interface` parameter (a generated Spec's closure type): makes the interface's object over the
     * lambda its method's types describe. Null for a lambda type.
     */
    val wrap: ((Any) -> Any)? = null,
  ) : ObjectLike {
    @Volatile
    private var resolved: TypeConverter<*>? = null

    override val converter: TypeConverter<*>
      get() = resolved ?: FunctionConverter(this).also { resolved = it }

    override fun toString(): String =
      (if (isSuspend) "suspend " else "") +
        params.joinToString(", ", "(", ") -> $returns").nullableSuffix(isNullable)
  }
}

private fun String.nullableSuffix(isNullable: Boolean) =
  this + if (isNullable) {
    "?"
  } else {
    ""
  }

val TypeDescriptor.isNullable: Boolean
  get() = when (this) {
    is TypeDescriptor.Primitive -> false
    is TypeDescriptor.PrimitiveArray -> isNullable
    is TypeDescriptor.Simple -> isNullable
    is TypeDescriptor.Parametrized -> isNullable
    is TypeDescriptor.Function -> isNullable
  }

@Suppress("UNCHECKED_CAST")
inline val TypeDescriptor.anyConverter: TypeConverter<Any>
  get() = converter as TypeConverter<Any>

/** Builds the converter of a [TypeDescriptor.Simple]. */
interface SimpleConverterFactory {
  fun create(descriptor: TypeDescriptor.Simple): TypeConverter<*>
}

/** Builds the converter of a [TypeDescriptor.Parametrized]. */
interface ParametrizedConverterFactory {
  fun create(descriptor: TypeDescriptor.Parametrized): TypeConverter<*>
}
