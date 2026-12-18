package dev.improve.rexc

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.JavaScriptThrowable
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.args.Trampoline
import java.nio.BufferOverflowException

private const val BUFFER_CAPACITY = 256 * 1024

/**
 * One member as Rust calls it: the JVM method (the trampoline Expo's compiler plugin generated, or
 * the member itself when it needs none) by [methodName] and [descriptor], its transport [shape],
 * and the [fingerprint] of its types. All but the method name come from the table the compiler
 * plugin stamped into the module (`rexc$ExpoModulesV2()`); nothing here reads an annotation or
 * reflects on a class.
 *
 * ```
 * shape  := ["a"] "(" arg* ")" result
 * arg    := Z | I | J | F | D   a scalar in its own JNI slot
 *         | S | L               an object in a JNI slot (`L` is not callable from Rust yet)
 *         | B                   a ByteArray in its JNI slot (Rust passes bytes, copied once)
 *         | f                   a lambda: Rust passes a closure, the member gets the plain lambda
 *         | b                   encoded on this thread's binary buffer (over 256 KiB: Expo's overflow slots)
 * result := V | Z | I | J | F | D | S | B | L | b
 * ```
 *
 * A leading `a` marks a `suspend`/`Promise` member, whose result always arrives on the buffer (`V`
 * for Unit). The JVM parameters are the slot arguments in declared order, then the payload length
 * when any argument is `b`, then the promise handle when the member is async.
 *
 * The shape is what JNI needs to call the method at all; the [fingerprint] covers what JNI never
 * sees: the layout of every buffered value (record fields, enum values, union variants, nesting).
 */
@CalledFromNative(by = "rexc/RexcCore.cpp")
class RexcMember internal constructor(
  @JvmField val name: String,
  @JvmField val methodName: String,
  @JvmField val descriptor: String,
  @JvmField val shape: String,
  @JvmField val fingerprint: String,
  /** The canonical text of the member's types, every record, enum and union spelled out. */
  @JvmField val signature: String,
) {
  /** What generated Rust passes when it binds this member: `shape#fingerprint`. */
  val binding: String get() = "$shape#$fingerprint"
}

@CalledFromNative(by = "rexc/RexcCore.cpp")
class RexcModuleBinding internal constructor(
  private val host: RexcHost,
  val name: String,
  @JvmField val instance: Module,
) {
  /** One line of the stamped table: `kind TAB jsName TAB shape TAB descriptor TAB fingerprint TAB signature`. */
  private class Entry(val kind: String, val jsName: String, val shape: String, val descriptor: String, val fingerprint: String, val signature: String)

  /** The compile-time table; null for a plain `@ExpoModule`, whose members all stay JavaScript-only. */
  private val table: List<Entry>? by lazy {
    instance.`rexc$ExpoModulesV2`()?.let { text ->
      text.lineSequence().filter(String::isNotEmpty).map { line ->
        val f = line.split('\t', limit = 6)
        Entry(f[0], f[1], f[2], f[3], f[4], f[5])
      }.toList()
    }
  }

  val isRexcModule: Boolean get() = table != null

  /** The module's exports, described once, the same way the JavaScript side describes them: the JVM method names. */
  private val builder: ModuleBuilder by lazy { ModuleBuilder().also { instance.`define$ExpoModulesV2`(it) } }

  private fun entry(kind: String, jsName: String): Entry? = table?.firstOrNull { it.kind == kind && it.jsName == jsName }

  private fun member(entry: Entry, methodName: String) =
    RexcMember(entry.jsName, methodName, entry.descriptor, entry.shape, entry.fingerprint, entry.signature)

  // --- Binding: what generated Rust calls once per member ----------------------------------------

  @CalledFromNative(by = "rexc/RexcCore.cpp")
  fun function(name: String, expected: String): RexcMember {
    val definition = builder.functions.firstOrNull { it.jsName == name }
    val member = entry("function", name)?.let { member(it, checkNotNull(definition).methodName) }
    return check(name, member, expected, definition != null, "function")
  }

  @CalledFromNative(by = "rexc/RexcCore.cpp")
  fun getter(name: String, expected: String): RexcMember {
    val definition = builder.properties.firstOrNull { it.jsName == name }
    val member = entry("getter", name)?.let { member(it, checkNotNull(definition).getterName) }
    return check(name, member, expected, definition != null, "property")
  }

  @CalledFromNative(by = "rexc/RexcCore.cpp")
  fun setter(name: String, expected: String): RexcMember {
    val definition = builder.properties.firstOrNull { it.jsName == name }
    if (entry("getter", name) != null && entry("setter", name) == null) {
      throw RexcBindException("ERR_REXC_NO_MEMBER", "${this.name}.$name is read-only, but the Rust binding sets it - regenerate the Rust bindings")
    }
    val member = entry("setter", name)?.let { member(it, checkNotNull(definition?.setterName)) }
    return check(name, member, expected, definition != null, "property")
  }

  private fun check(name: String, member: RexcMember?, expected: String, exists: Boolean, kind: String): RexcMember {
    if (member == null) {
      throw RexcBindException(
        "ERR_REXC_NO_MEMBER",
        if (exists) {
          "${this.name}.$name is JavaScript-only (@JS), but the Rust binding calls it - regenerate the Rust bindings, or mark it @Rexc"
        } else {
          "${this.name} has no $kind '$name' - the Rust bindings are older than the module; regenerate them"
        },
      )
    }
    val expectedShape = expected.substringBefore('#')
    if (expectedShape.isNotEmpty() && expectedShape != member.shape) {
      throw RexcBindException(
        "ERR_REXC_DRIFT",
        "${this.name}.$name changed its JNI shape: the Rust bindings were generated for $expectedShape, the module " +
          "now has ${member.shape} (${member.signature}) - regenerate the Rust bindings",
      )
    }
    val expectedFingerprint = expected.substringAfter('#', "")
    if (expectedFingerprint.isNotEmpty() && expectedFingerprint != member.fingerprint) {
      throw RexcBindException(
        "ERR_REXC_DRIFT",
        "${this.name}.$name changed its types: the Rust bindings were generated for fingerprint $expectedFingerprint, " +
          "the module now has ${member.fingerprint} (${member.signature}) - regenerate the Rust bindings",
      )
    }
    return member
  }

  // --- Over 256 KiB: Expo's overflow route -------------------------------------------------------

  /** A direct buffer of [length] bytes the core copies Rust's spilled arguments into. */
  @CalledFromNative(by = "rexc/RexcCore.cpp")
  @JvmName("overflowBuffer")
  fun overflowBuffer(length: Int): BinaryBuffer = BinaryBuffer.allocate(length)

  /**
   * Buffered arguments that did not fit the thread's 256 KiB buffer, encoded in [buffer] exactly as
   * they would have been on it. Each is decoded with its parameter's converter and handed to the
   * trampoline the way Expo's JSI path hands a payload too big for the buffer: as a bridge value in
   * `Trampoline`'s overflow slots, which it reads when the payload length is `OVERFLOW_ARGUMENTS`.
   */
  @CalledFromNative(by = "rexc/RexcCore.cpp")
  @JvmName("overflowArguments")
  fun overflowArguments(name: String, shape: String, buffer: BinaryBuffer) {
    val definition = checkNotNull(builder.functions.firstOrNull { it.jsName == name }) { "no function $name" }
    val codes = shape.substringAfter('(').substringBefore(')')
    val slots = Trampoline.prepareOverflowArguments()
    var next = 0
    codes.forEachIndexed { index, code ->
      if (code != 'b') return@forEachIndexed
      val converter = definition.argTypes[index].anyConverter
      val value = converter.readFromBuffer(buffer)
      slots[next++] = if (value != null && converter.isPassthrough) value else converter.toJni(value)
    }
  }

  /**
   * A buffered result the trampoline could not fit (it returned `OVERFLOW_RESULT` and kept the bridge
   * value), re-encoded into a direct buffer that holds it. Its position is the length.
   */
  @CalledFromNative(by = "rexc/RexcCore.cpp")
  @JvmName("overflowResult")
  fun overflowResult(name: String): BinaryBuffer {
    val definition = checkNotNull(builder.functions.firstOrNull { it.jsName == name }) { "no function $name" }
    val converter = definition.returnType.anyConverter
    val bridge = Trampoline.takeOverflowResult()
    val value = if (bridge != null && converter.isPassthrough) bridge else converter.fromJni(bridge)
    var size = 2 * BUFFER_CAPACITY
    while (true) {
      val buffer = BinaryBuffer.allocate(size)
      try {
        converter.writeToBuffer(buffer, value)
        return buffer
      } catch (_: BufferOverflowException) {
        size *= 2
      }
    }
  }

  @CalledFromNative(by = "rexc/RexcCore.cpp")
  fun subscribe(name: String, expected: String, subscription: Long): Boolean {
    val export = entry("event", name) ?: return false
    if (expected.isNotEmpty() && expected != export.fingerprint) {
      throw RexcBindException(
        "ERR_REXC_DRIFT",
        "${this.name}.$name changed its payload: the Rust bindings were generated for fingerprint $expected, the " +
          "module now has ${export.fingerprint} (${export.signature}) - regenerate the Rust bindings",
      )
    }
    val event = instance.events.orEmpty().firstOrNull { it.name == name } ?: return false
    host.events.subscribe(event, subscription)
    return true
  }

  /** The `@Rexc` members and events Rust may bind, as `kind:jsName` (a diagnostic; the manifest is the compiler's). */
  val rexcMembers: List<String> get() = table.orEmpty().map { "${it.kind}:${it.jsName}" }
}

/** A failure binding Rust to a module: reported to Rust with [code], never a JNI crash. */
class RexcBindException(override val code: String, message: String) : JavaScriptThrowable(message)
