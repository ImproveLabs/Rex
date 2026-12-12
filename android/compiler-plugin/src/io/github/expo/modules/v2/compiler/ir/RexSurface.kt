package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import java.io.File
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.ir.declarations.IrAnnotationContainer
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrEnumEntry
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.declarations.IrValueParameter
import org.jetbrains.kotlin.ir.expressions.IrConst
import org.jetbrains.kotlin.ir.expressions.IrEnumConstructorCall
import org.jetbrains.kotlin.ir.expressions.IrGetValue
import org.jetbrains.kotlin.ir.types.IrSimpleType
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.IrTypeProjection
import org.jetbrains.kotlin.ir.types.classFqName
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.types.isMarkedNullable
import org.jetbrains.kotlin.ir.types.makeNotNull
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.util.primaryConstructor
import org.jetbrains.kotlin.ir.util.properties

/**
 * Rex: the Rust surface of a compilation's `@RexModule` classes - what their generated Specs declare - worked
 * out once, at compile time.
 *
 * For each member it settles the JNI [shape][RexMemberEntry.shape] (from the same transport plans the
 * trampolines are generated from, checked against the shape the Spec pins), the canonical
 * [signature][RexMemberEntry.signature] with every record, enum and union spelled out, and takes the
 * [fingerprint][RexMemberEntry.fingerprint] the Spec pins. Two things are made from the same entries, so
 * they cannot disagree:
 *
 * - the table each module's generated `rex$ExpoModulesV2()` returns, which the runtime reads instead
 *   of annotations or reflection, and against which it checks the Rust bindings at bind time;
 * - the manifest (Expo's `scan-exports` JSON shape) written to `rexManifestOutput`, which the Rust
 *   bindings are generated from.
 */
internal class RexSurface(
  /** Reports a binding the plugin cannot make as written: a Spec member without its pins, or pinned to another shape. */
  private val report: (String) -> Unit,
) {
  private val modules = mutableListOf<Map<String, Any?>>()
  private val records = LinkedHashMap<String, Map<String, Any?>>()
  private val enums = LinkedHashMap<String, Map<String, Any?>>()
  private val unions = LinkedHashMap<String, Map<String, Any?>>()

  /**
   * The entries of [moduleClass]'s Rust-callable members and events (those its generated Spec declares), also
   * recorded for the manifest. Each carries the fingerprint the Spec pins; its shape is derived here, from the same
   * plans the trampolines are generated from, and must equal the pinned one (`REX_SPEC_TRANSPORT`).
   */
  fun describe(moduleClass: IrClass, jsName: String, exported: List<Exported>): List<RexMemberEntry> {
    val entries = mutableListOf<RexMemberEntry>()
    val functions = mutableListOf<Map<String, Any?>>()
    val properties = mutableListOf<Map<String, Any?>>()
    val events = mutableListOf<Map<String, Any?>>()

    for (export in exported) {
      when (export) {
        is ExportedFunction -> {
          val spec = export.spec ?: continue
          val entry = functionEntry(export, pin(spec, "${jsName}.${export.jsName}"), "${jsName}.${export.jsName}")
          entries += entry
          functions += mapOf(
            "name" to export.function.name.asString(),
            "jsName" to export.jsName,
            "async" to export.isAsync,
            "parameters" to export.function.parameters
              .filter { it.kind == IrParameterKind.Regular }
              .zip(export.arguments) { parameter, plan -> mapOf("name" to parameter.name.asString(), "type" to node(plan.type)) },
            "returns" to export.result.type.takeUnless { it.isUnitType() }?.let(::node),
            "rex" to entry.json(),
          )
        }

        is ExportedProperty -> {
          val spec = export.spec ?: continue
          val where = "${jsName}.${export.jsName}"
          val getter = pinned(
            "getter", export.jsName,
            "()" + resultCode(export.getterPlan),
            "()->" + canonical(export.getterPlan.type),
            pin(spec.getter, "the getter of $where"),
            where,
          )
          entries += getter
          val setterPlan = export.setterPlan?.takeIf { export.property.isVar }
          val setter = setterPlan?.let { plan ->
            pinned(
              "setter", export.jsName, "(" + argumentCode(plan) + ")V", "(" + canonical(plan.type) + ")->Unit",
              pin(spec.setter, "the setter of $where"),
              where,
            )
          }
          setter?.let { entries += it }
          properties += mapOf(
            "name" to export.property.name.asString(),
            "jsName" to export.jsName,
            "type" to node(export.getterPlan.type),
            "rex" to mapOf("getter" to getter.json(), "setter" to setter?.json()),
          )
        }

        is ExportedEvent -> {
          if (!export.rex) continue
          val entry = RexMemberEntry(
            "event", export.jsName, "", canonical(export.payload.type),
            pin(export.property, "${jsName}.${export.jsName}").fingerprint,
          )
          entries += entry
          events += mapOf(
            "name" to export.property.name.asString(),
            "jsName" to export.jsName,
            "payload" to export.payload.type.takeUnless { it.isUnitType() }?.let(::node),
            "rex" to entry.json(),
          )
        }
      }
    }

    modules += mapOf(
      "name" to moduleClass.name.asString(),
      "jsName" to jsName,
      "file" to moduleClass.kotlinFqName.asString(),
      "functions" to functions,
      "properties" to properties,
      "events" to events,
    )
    return entries
  }

  /** The manifest of everything [describe] saw, written to [output]. */
  fun write(output: File) {
    val document = mapOf(
      "schemaVersion" to 13,
      "producer" to "rex (expo-modules-v2 compiler plugin)",
      "platform" to "android",
      "exports" to mapOf(
        "modules" to modules,
        "records" to records.values.toList(),
        "enums" to enums.values.toList(),
        "unions" to unions.values.toList(),
      ),
    )
    output.parentFile?.mkdirs()
    output.writeText(RexJson.write(document) + "\n")
  }

  // --- Shapes ------------------------------------------------------------------------------------

  /** What a Spec member pins: `@RexPin(fingerprint, shape)` on the member, or on the accessor of a property. */
  private class Pin(val fingerprint: String, val shape: String)

  private fun pin(declaration: IrAnnotationContainer?, where: String): Pin {
    val annotation = declaration?.getAnnotation(Identifiers.FqNames.REX_PIN_ANNOTATION)
    val fingerprint = annotation.stringArgument(Identifiers.Names.ARG_FINGERPRINT)
    if (fingerprint == null || !FINGERPRINT.matches(fingerprint)) {
      report(
        "REX_SPEC_UNPINNED: $where has no @RexPin with a fingerprint of 16 lowercase hexadecimal digits. Its Spec " +
          "was edited by hand or is not one rex-codegen generated: regenerate it",
      )
      return Pin("0000000000000000", "")
    }
    return Pin(fingerprint, annotation.stringArgument(Identifiers.Names.ARG_SHAPE).orEmpty())
  }

  /** An entry whose derived [shape] must be the one [pin] gives: a difference fails the build. */
  private fun pinned(kind: String, jsName: String, shape: String, signature: String, pin: Pin, where: String): RexMemberEntry {
    if (pin.shape != shape) {
      report(
        "REX_SPEC_TRANSPORT: the $kind $where is pinned to the JNI shape '${pin.shape}', but its Kotlin types " +
          "($signature) cross as '$shape'. A generated Spec cannot disagree with itself: it was edited by hand, " +
          "or rex-codegen and the compiler plugin apply different transport rules (a bug in Rex)",
      )
    }
    return RexMemberEntry(kind, jsName, shape, signature, pin.fingerprint)
  }

  private fun functionEntry(export: ExportedFunction, pin: Pin, where: String): RexMemberEntry {
    val shape = StringBuilder()
    if (export.isAsync) shape.append('a')
    shape.append('(')
    export.arguments.forEach { shape.append(argumentCode(it)) }
    shape.append(')')
    shape.append(
      when {
        export.isAsync -> if (export.result.type.isUnitType()) 'V' else 'b'
        else -> resultCode(export.result)
      },
    )
    val signature = (if (export.isAsync) "async " else "") +
      export.arguments.joinToString(",", "(", ")") { canonical(it.type) } + "->" + canonical(export.result.type)
    return pinned("function", export.jsName, shape.toString(), signature, pin, where)
  }

  private fun argumentCode(plan: ValuePlan): String = when {
    plan.buffered -> "b"
    isRexBuffer(plan) -> "X"
    isSharedRef(plan) -> "P"
    // A lambda parameter: Rust passes a closure, Kotlin gets the plain lambda type.
    plan.kind == ValueKind.FUNCTION -> "f"
    isByteArray(plan) -> "B"
    arrayCode(plan) != null -> arrayCode(plan)!!.toString()
    else -> jniCode(plan.jniType).toString()
  }

  // Other non-null primitive arrays, as arguments: their JNI slot carries the JVM array (one copy, no
  // buffer limit). One letter each, so a shape stays one character per slot.
  private fun arrayCode(plan: ValuePlan): Char? =
    if (plan.kind != ValueKind.PRIMITIVE_ARRAY || plan.type.isMarkedNullable()) null
    else ARRAY_CODES[plan.type.classFqName?.asString()]

  private fun resultCode(plan: ValuePlan): String = when {
    plan.buffered -> "b"
    isRexBuffer(plan) -> "X"
    isSharedRef(plan) -> "P"
    isByteArray(plan) -> "B"
    else -> jniCode(plan.jniType).toString()
  }

  // A platform object (`SharedRef<T>`, nullable or not) rides its JNI slot (`P`): Rust holds a global reference to the
  // object it carries (DESIGN.md, "Platform objects").
  private fun isSharedRef(plan: ValuePlan): Boolean = plan.type.classFqName?.asString() == SHARED_REF

  // A non-null Rex buffer rides its JNI slot as itself (`X`): Rust holds a global reference to it and
  // its memory, shared, not copied (DESIGN.md, "Buffers").
  private fun isRexBuffer(plan: ValuePlan): Boolean =
    !plan.type.isMarkedNullable() && plan.type.classFqName?.asString() == REX_BUFFER

  // A non-null ByteArray rides its JNI slot as a byte[] (one copy, no 256 KiB buffer limit).
  private fun isByteArray(plan: ValuePlan): Boolean =
    plan.kind == ValueKind.PRIMITIVE_ARRAY && !plan.type.isMarkedNullable() &&
      plan.type.classFqName?.asString() == "kotlin.ByteArray"

  private fun jniCode(type: IrType): Char {
    if (type.isMarkedNullable()) return if (type.classFqName?.asString() == "kotlin.String") 'S' else 'L'
    return when (type.classFqName?.asString()) {
      "kotlin.Boolean" -> 'Z'
      "kotlin.Int" -> 'I'
      "kotlin.Long" -> 'J'
      "kotlin.Float" -> 'F'
      "kotlin.Double" -> 'D'
      "kotlin.Unit" -> 'V'
      "kotlin.String" -> 'S'
      else -> 'L'
    }
  }

  // --- Canonical signatures ------------------------------------------------------------------------

  /**
   * The canonical text of [type]: what a member's fingerprint hashes. Field names and order, enum
   * raw values and union variants are all in it, so a change that keeps the JNI shape but moves
   * bytes on the buffer still changes the fingerprint.
   */
  private fun canonical(type: IrType, seen: MutableSet<IrClass> = HashSet()): String {
    val nullable = type.isMarkedNullable()
    val bare = type.makeNotNull()
    val fqName = bare.classFqName?.asString()
    val owner = bare.classOrNull?.owner
    val text = when {
      fqName in SIMPLE_NAMES -> SIMPLE_NAMES.getValue(fqName!!)
      fqName in LIST_NAMES -> "List<" + canonical(argument(bare, 0), seen) + ">"
      fqName in SET_NAMES -> "Set<" + canonical(argument(bare, 0), seen) + ">"
      fqName in MAP_NAMES -> "Map<" + canonical(argument(bare, 0), seen) + "," + canonical(argument(bare, 1), seen) + ">"
      fqName == "kotlin.Array" -> "Array<" + canonical(argument(bare, 0), seen) + ">"
      fqName == Identifiers.FqNames.PROMISE.asString() -> "Promise<" + canonical(argument(bare, 0), seen) + ">"
      // The carried class by its full name: changing it changes the fingerprint, so a stale binding fails at bind.
      fqName == SHARED_REF -> "SharedRef<" + carriedClass(bare) + ">"
      // A primitive `fun interface` reads as the lambda type of its method: Rust takes the same closure for both.
      fqName != null && (FunctionTypes.isFunction(fqName) || FunctionTypes.primitiveSam(bare) != null) -> {
        val (parameters, result) = FunctionTypes.parametersAndResult(bare)!!
        (if (FunctionTypes.isSuspendFunction(fqName)) "suspend " else "") +
          parameters.joinToString(",", "fn(", ")") { canonical(it, seen) } + "->" + canonical(result, seen)
      }
      owner == null -> fqName ?: "?"
      // A type inside itself (a union case or record field that holds its own type) by name only.
      owner in seen -> owner.name.asString()
      else -> {
        // On the path while its parts are written, and off it after: only this call removes it, so a
        // nested reference to it (seen, by name) leaves the outer one on the path.
        seen.add(owner)
        try {
          when {
            owner.hasAnnotation(Identifiers.FqNames.RECORD_ANNOTATION) ->
              owner.name.asString() + recordFields(owner).joinToString(",", "{", "}") { field ->
                field.name + (if (field.optional) "=" else ":") + canonical(field.type, seen)
              }
            owner.kind == ClassKind.ENUM_CLASS ->
              owner.name.asString() + enumCases(owner).second.joinToString("|", "{", "}") { it.second }
            owner.isUnionDeclaration() ->
              owner.name.asString() + unionVariants(owner).joinToString("|", "(", ")") { variant ->
                variant.tag + ":" + (variant.valueType?.let { canonical(it, seen) } ?: "tag")
              }
            else -> owner.name.asString()
          }
        } finally {
          seen.remove(owner)
        }
      }
    }
    return if (nullable) "$text?" else text
  }

  private fun argument(type: IrType, index: Int): IrType =
    ((type as? IrSimpleType)?.arguments?.getOrNull(index) as? IrTypeProjection)?.type
      ?: error("Rex: ${type.classFqName} has no type argument $index")

  // --- Manifest type nodes ---------------------------------------------------------------------------

  private fun node(type: IrType): Map<String, Any?> {
    if (type.isMarkedNullable()) return mapOf("kind" to "optional", "wrapped" to node(type.makeNotNull()))
    val fqName = type.classFqName?.asString()
    val owner = type.classOrNull?.owner
    return when {
      fqName in SIMPLE_NAMES && fqName !in PRIMITIVE_ARRAYS ->
        mapOf("kind" to "primitive", "name" to SIMPLE_NAMES.getValue(fqName!!))
      fqName in PRIMITIVE_ARRAYS ->
        mapOf("kind" to "array", "native" to true, "element" to mapOf("kind" to "primitive", "name" to PRIMITIVE_ARRAYS.getValue(fqName!!)))
      fqName in LIST_NAMES || fqName in SET_NAMES || fqName == "kotlin.Array" ->
        mapOf("kind" to "array", "element" to node(argument(type, 0)))
      fqName in MAP_NAMES -> mapOf("kind" to "dictionary", "key" to node(argument(type, 0)), "value" to node(argument(type, 1)))
      fqName == Identifiers.FqNames.PROMISE.asString() -> mapOf("kind" to "promise", "wrapped" to node(argument(type, 0)))
      fqName != null && (FunctionTypes.isFunction(fqName) || FunctionTypes.primitiveSam(type) != null) -> {
        val (parameters, result) = FunctionTypes.parametersAndResult(type)!!
        mapOf(
          "kind" to "function",
          "suspend" to FunctionTypes.isSuspendFunction(fqName),
          "parameters" to parameters.map(::node),
          "returns" to node(result),
        )
      }
      fqName == REX_BUFFER -> mapOf("kind" to "buffer")
      fqName == SHARED_REF -> mapOf("kind" to "sharedRef", "name" to carriedClass(type))
      owner == null -> mapOf("kind" to "unknown", "name" to fqName)
      owner.hasAnnotation(Identifiers.FqNames.RECORD_ANNOTATION) -> ref(owner, "record").also { record(owner) }
      owner.kind == ClassKind.ENUM_CLASS -> ref(owner, "enum").also { enum(owner) }
      owner.isUnionDeclaration() -> ref(owner, "union").also { union(owner) }
      else -> mapOf("kind" to "unknown", "name" to fqName)
    }
  }

  /** The class a `SharedRef<T>` carries: `T`'s full name. */
  private fun carriedClass(type: IrType): String = argument(type, 0).classFqName?.asString() ?: "?"

  private fun ref(owner: IrClass, refKind: String) =
    mapOf("kind" to "ref", "name" to owner.name.asString(), "refKind" to refKind)

  private fun record(owner: IrClass) {
    val key = owner.kotlinFqName.asString()
    if (key in records) return
    records[key] = emptyMap() // reserves the slot: a record may refer to itself
    records[key] = mapOf(
      "name" to owner.name.asString(),
      "file" to key,
      "properties" to recordFields(owner).map { field ->
        mapOf("name" to field.name, "type" to node(field.type), "required" to !field.optional)
      },
    )
  }

  private fun enum(owner: IrClass) {
    val key = owner.kotlinFqName.asString()
    if (key in enums) return
    val (rawType, cases) = enumCases(owner)
    enums[key] = mapOf(
      "name" to owner.name.asString(),
      "file" to key,
      "rawType" to mapOf("kind" to "primitive", "name" to rawType),
      "cases" to cases.map { (name, raw) -> mapOf("name" to name, "rawValue" to if (rawType == "Int") raw.toInt() else raw) },
    )
  }

  private fun union(owner: IrClass) {
    val key = owner.kotlinFqName.asString()
    if (key in unions) return
    unorderedVariant(owner)?.let { variant ->
      error(
        "Rex: the union $key comes from another compilation and declares its variant ${variant.name} outside it, so " +
          "the order its codec gives the cases is unknown here: declare the variants inside the union",
      )
    }
    unions[key] = emptyMap()
    unions[key] = mapOf(
      "name" to owner.name.asString(),
      "file" to key,
      "sameBridge" to false,
      "members" to unionVariants(owner).map { variant -> mapOf("name" to variant.tag, "type" to variant.valueType?.let(::node)) },
    )
  }

  // --- Records and enums, read as the codecs read them ---------------------------------------------

  private class Field(val name: String, val type: IrType, val optional: Boolean)

  /** The primary constructor's properties, in order: the record codec's field order. */
  private fun recordFields(record: IrClass): List<Field> {
    val constructor = record.primaryConstructor ?: return emptyList()
    val properties = record.properties.associateBy { it.name }
    return constructor.parameters
      .filter { it.kind == IrParameterKind.Regular && it.name in properties }
      .map { Field(it.name.asString(), it.type, it.defaultValue != null) }
  }

  /**
   * The raw type and (entry, raw value) pairs of an enum, by the rule `EnumConverter` applies at run
   * time: an entry crosses as its name, or as the value of the enum's one `String` or `Int` property.
   * Raw values are read from the entries' constructor arguments, which only an enum compiled in this
   * compilation has in its IR; an enum from a library falls back to its entry names.
   */
  private fun enumCases(enumClass: IrClass): Pair<String, List<Pair<String, String>>> {
    val entries = enumClass.declarations.filterIsInstance<IrEnumEntry>()
    val field = enumClass.declarations.filterIsInstance<IrProperty>().singleOrNull { it.backingField?.isStatic == false }
    val fieldType = field?.backingField?.type?.classFqName?.asString()
    val rawType = if (fieldType == "kotlin.Int") "Int" else "String"
    return rawType to entries.map { entry ->
      val raw = field?.let { entryValue(enumClass, entry, it) }?.value?.toString() ?: entry.name.asString()
      entry.name.asString() to raw
    }
  }

  private fun entryValue(enumClass: IrClass, entry: IrEnumEntry, property: IrProperty): IrConst? {
    val call = entry.initializerExpression?.expression as? IrEnumConstructorCall ?: return null
    if (call.symbol.owner.parent != enumClass) return null
    val parameter = (property.backingField?.initializer?.expression as? IrGetValue)?.symbol?.owner as? IrValueParameter
      ?: return null
    return (call.arguments.getOrNull(parameter.indexInParameters) ?: parameter.defaultValue?.expression) as? IrConst
  }

  private fun IrType.isUnitType() = classFqName?.asString() == "kotlin.Unit"

  private companion object {
    val FINGERPRINT = Regex("[0-9a-f]{16}")

    /// Shape codes of primitive-array arguments other than ByteArray (`B`), and their JNI descriptors.
    const val REX_BUFFER = "dev.improve.rex.RexBuffer"
    const val SHARED_REF = "io.github.expo.modules.v2.SharedRef"
    val ARRAY_CODES = mapOf(
      "kotlin.IntArray" to 'N', "kotlin.LongArray" to 'G', "kotlin.FloatArray" to 'R', "kotlin.DoubleArray" to 'U',
      "kotlin.BooleanArray" to 'O',
    )
    val PRIMITIVE_ARRAYS = mapOf(
      "kotlin.ByteArray" to "Byte", "kotlin.IntArray" to "Int", "kotlin.LongArray" to "Long",
      "kotlin.FloatArray" to "Float", "kotlin.DoubleArray" to "Double", "kotlin.BooleanArray" to "Boolean",
      "kotlin.ShortArray" to "Short", "kotlin.CharArray" to "Char",
    )
    val SIMPLE_NAMES = mapOf(
      "kotlin.Boolean" to "Boolean", "kotlin.Byte" to "Byte", "kotlin.Short" to "Short", "kotlin.Char" to "Char",
      "kotlin.Int" to "Int", "kotlin.Long" to "Long", "kotlin.Float" to "Float", "kotlin.Double" to "Double",
      "kotlin.String" to "String", "kotlin.Unit" to "Unit", "kotlin.Any" to "Any",
    ) + PRIMITIVE_ARRAYS.mapValues { (fqName, _) -> fqName.removePrefix("kotlin.") }
    val LIST_NAMES = setOf("kotlin.collections.List", "kotlin.collections.MutableList", "kotlin.collections.Collection", "kotlin.collections.Iterable")
    val SET_NAMES = setOf("kotlin.collections.Set", "kotlin.collections.MutableSet")
    val MAP_NAMES = setOf("kotlin.collections.Map", "kotlin.collections.MutableMap")
  }
}

/**
 * One Rust-callable member or event as the plugin stamps it: one line of `rex$ExpoModulesV2()`'s table. The
 * [fingerprint] is the one the Spec pins; the [signature] is the plugin's own canonical text, kept for the manifest
 * and for drift messages.
 */
internal class RexMemberEntry(
  val kind: String,
  val jsName: String,
  val shape: String,
  val signature: String,
  val fingerprint: String,
) {

  /** The JVM descriptor of the method Rust calls, or empty when the shape is not one Rust can call. */
  val descriptor: String = jniDescriptor(shape)

  fun line(): String = listOf(kind, jsName, shape, descriptor, fingerprint, signature).joinToString("\t")

  fun json(): Map<String, Any?> = mapOf("shape" to shape, "signature" to signature, "fingerprint" to fingerprint)
}

/**
 * The JVM descriptor a shape stands for, by the trampoline layout (`TrampolinePoet`): the slot
 * arguments in order, then `payloadLength: Int` when any argument is buffered, then the
 * `PromiseHandle` of an async call; a buffered result returns the bytes it wrote, an async call
 * returns nothing. A shape with an opaque `L` has no descriptor: Rust cannot call it.
 */
internal fun jniDescriptor(shape: String): String {
  if (shape.isEmpty() || 'L' in shape) return ""
  val async = shape.startsWith('a')
  val args = shape.substringAfter('(').substringBefore(')')
  val result = shape.substringAfter(')')
  val out = StringBuilder("(")
  for (code in args) {
    when (code) {
      'S' -> out.append("Ljava/lang/String;")
      'f' -> out.append("Ljava/lang/Object;")
      'B' -> out.append("[B")
      'N' -> out.append("[I")
      'G' -> out.append("[J")
      'R' -> out.append("[F")
      'U' -> out.append("[D")
      'O' -> out.append("[Z")
      'X' -> out.append("Ldev/improve/rex/RexBuffer;")
      'P' -> out.append(SHARED_REF_DESCRIPTOR)
      'b' -> Unit
      else -> out.append(code)
    }
  }
  if ('b' in args) out.append('I')
  if (async) out.append('L').append(Identifiers.Classes.PromiseHandle.asString()).append(';')
  out.append(')')
  out.append(
    when {
      async -> "V"
      result == "b" -> "I"
      result == "S" -> "Ljava/lang/String;"
      result == "B" -> "[B"
      result == "X" -> "Ldev/improve/rex/RexBuffer;"
      result == "P" -> SHARED_REF_DESCRIPTOR
      else -> result
    },
  )
  return out.toString()
}

/** The JVM type of a platform-object slot (`P`): the erased `SharedRef`, whatever it carries. */
private const val SHARED_REF_DESCRIPTOR = "Lio/github/expo/modules/v2/SharedRef;"

/** Just enough JSON for the manifest, with sorted-free, insertion-ordered objects and 2-space indents. */
internal object RexJson {
  fun write(value: Any?): String = StringBuilder().also { write(it, value, 0) }.toString()

  private fun write(out: StringBuilder, value: Any?, indent: Int) {
    when (value) {
      null -> out.append("null")
      is String -> string(out, value)
      is Number, is Boolean -> out.append(value)
      is Map<*, *> -> {
        val entries = value.entries.filter { it.value != null }
        if (entries.isEmpty()) {
          out.append("{}")
          return
        }
        out.append("{\n")
        entries.forEachIndexed { index, (key, item) ->
          out.append("  ".repeat(indent + 1))
          string(out, key.toString())
          out.append(": ")
          write(out, item, indent + 1)
          if (index < entries.size - 1) out.append(',')
          out.append('\n')
        }
        out.append("  ".repeat(indent)).append('}')
      }
      is List<*> -> {
        if (value.isEmpty()) {
          out.append("[]")
          return
        }
        out.append("[\n")
        value.forEachIndexed { index, item ->
          out.append("  ".repeat(indent + 1))
          write(out, item, indent + 1)
          if (index < value.size - 1) out.append(',')
          out.append('\n')
        }
        out.append("  ".repeat(indent)).append(']')
      }
      else -> string(out, value.toString())
    }
  }

  private fun string(out: StringBuilder, value: String) {
    out.append('"')
    for (char in value) {
      when (char) {
        '"' -> out.append("\\\"")
        '\\' -> out.append("\\\\")
        '\n' -> out.append("\\n")
        '\t' -> out.append("\\t")
        else -> if (char < ' ') out.append("\\u%04x".format(char.code)) else out.append(char)
      }
    }
    out.append('"')
  }
}
