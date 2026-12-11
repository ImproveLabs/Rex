// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Buffer
import io.github.expo.modules.v2.BufferMode
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.buffered
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.moduleDefinitionOf
import kotlinx.coroutines.delay

/**
 * A `suspend` export's generated trampoline.
 *
 * The shape it pins: `Unit` return whatever the export declares, a trailing `PromiseHandle` after
 * `payloadLength`, buffered arguments still decoded eagerly and synchronously, and the user's body
 * wrapped in a `suspend` lambda handed to `PromiseHandle.launch`. The result reaches JavaScript
 * through the handle, so it never appears in the JVM signature.
 */
@ExpoModule
class AsyncShapes : Module() {
    // No buffered value anywhere: slots only, so the trampoline is (I, PromiseHandle)V.
    @JS
    @BufferMode(Buffer.NO)
    suspend fun scale(value: Int): Int {
        delay(1)
        return value * 2
    }

    // A buffered argument AND a buffered result: (I, PromiseHandle)V, where the leading I is
    // payloadLength.
    @JS
    suspend fun greet(name: String): String = "Hello, $name!"

    // A buffered argument beside a slot argument, so payloadLength sits between them and the
    // PromiseHandle still comes last: (I, I, PromiseHandle)V.
    @JS
    suspend fun repeat(@BufferMode(Buffer.NO) times: Int, value: String): String = value.repeat(times)

    // Nothing to resolve with. The trampoline still returns Unit, not the export's Unit.
    @JS
    suspend fun clear(): Unit = delay(1)
}

private const val TRAMPOLINE = "__trampoline\$ExpoModulesV2"

fun box(): String {
    assertExports(moduleDefinitionOf<AsyncShapes>()) {
        function("scale") {
            args(slot<Int>())
            returns(slot<Int>())
            trampoline()
            async()
        }
        function("greet") {
            args(buffered<String>())
            returns(slot<String>())
            trampoline()
            async()
        }
        function("repeat") {
            args(slot<Int>(), buffered<String>())
            returns(slot<String>())
            trampoline()
            async()
        }
        function("clear") {
            trampoline()
            async()
        }
    }

    val clazz = AsyncShapes::class.java
    val int = Int::class.javaPrimitiveType
    val handle = Class.forName("io.github.expo.modules.v2.async.PromiseHandle")

    // Every suspend export gets a trampoline, even one whose values would all cross unchanged.
    val scale = clazz.getDeclaredMethod("scale$TRAMPOLINE", int, handle)
    if (scale.returnType != Void.TYPE) return "scale returns ${scale.returnType}"

    // The buffered argument collapses into payloadLength, and the PromiseHandle follows it.
    val greet = clazz.getDeclaredMethod("greet$TRAMPOLINE", int, handle)
    if (greet.returnType != Void.TYPE) return "greet returns ${greet.returnType}"

    // Slot argument, then payloadLength, then the PromiseHandle.
    clazz.getDeclaredMethod("repeat$TRAMPOLINE", int, int, handle)

    val clear = clazz.getDeclaredMethod("clear$TRAMPOLINE", handle)
    if (clear.returnType != Void.TYPE) return "clear returns ${clear.returnType}"

    // The user's own methods keep their suspend signature: a trailing Continuation, untouched.
    val continuation = Class.forName("kotlin.coroutines.Continuation")
    clazz.getDeclaredMethod("scale", int, continuation)
    clazz.getDeclaredMethod("greet", String::class.java, continuation)

    // A synchronous export in the same module must be unaffected: no PromiseHandle, no trampoline.
    if (clazz.declaredMethods.any { it.name == "scale" && it.parameterTypes.contains(handle) }) {
        return "the user's own method was rewritten"
    }

    return "OK"
}
