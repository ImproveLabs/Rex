// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.TypedArray
import io.github.expo.modules.v2.jsi.JavaScriptObject
import io.github.expo.modules.v2.jsi.JavaScriptValue
import io.github.expo.modules.v2.async.Promise
import dev.improve.rex.Rex
import dev.improve.rex.RexBuffer
import dev.improve.rex.RexModule
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec

@ExpoSharedObject
class RexHandle : SharedObject()

class Canvas

@ExpoSharedObject
class CanvasRef(canvas: Canvas) : SharedRef<Canvas>(canvas)

@RexSpec(name = "RexChecked")
abstract class RexChecked : Module() {
    // Accepted: plain values cross to Rust.
    @Rex
    fun fine(values: List<Int>, name: String?): Map<String, Double> = emptyMap()

    // JavaScript-only types: each points at @JS.
    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>takesValue<!>(value: JavaScriptValue): Int = 0

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>returnsObject<!>(): JavaScriptObject? = null

    // A lambda parameter: Rust passes a closure.
    @Rex
    fun takesCallback(callback: (Int) -> Unit) = callback(1)

    @Rex
    fun takesSuspendCallback(callback: suspend (String) -> Boolean) = Unit

    @Rex
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE, REX_MEMBER_WITH_JS_ONLY_TYPE!>returnsCallback<!>(): (Int) -> Unit = {}

    @Rex
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE, REX_MEMBER_WITH_JS_ONLY_TYPE!>callbackOfCallback<!>(callback: ((Int) -> Unit) -> Unit) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>callbackTakingValue<!>(callback: (JavaScriptValue) -> Unit) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>takesTypedArray<!>(bytes: TypedArray) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>nested<!>(values: List<JavaScriptValue>) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>dynamic<!>(value: Any) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>handle<!>(): RexHandle = RexHandle()

    @Rex
    var <!REX_MEMBER_WITH_JS_ONLY_TYPE!>held<!>: JavaScriptValue? = null

    // Platform objects: a SharedRef on its own, in either direction.
    @Rex
    fun takesRef(target: SharedRef<Canvas>?, other: SharedRef<Canvas>) = Unit

    @Rex
    fun returnsRef(): SharedRef<Canvas> = TODO()

    @Rex
    fun refCallback(callback: (SharedRef<Canvas>?) -> SharedRef<Canvas>) = Unit

    @Rex
    var refProperty: SharedRef<Canvas>? = null

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>refInList<!>(targets: List<SharedRef<Canvas>>) = Unit

    // An async result: Kotlin lends the handle until Rust has decoded the result.
    @Rex
    suspend fun refLater(): SharedRef<Canvas> = TODO()

    @Rex
    suspend fun bufferLater(): RexBuffer = TODO()

    @Rex
    suspend fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>buffersLater<!>(): List<RexBuffer> = TODO()

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>bufferPromise<!>(): Promise<RexBuffer> = TODO()

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>refInSuspendCallback<!>(callback: suspend (SharedRef<Canvas>) -> Unit) = Unit

    @Rex
    fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>refSubclass<!>(target: CanvasRef) = Unit

    // The same members are fine as @JS.
    @JS
    fun jsValue(value: JavaScriptValue): Int = 0

    @JS
    fun jsCallback(callback: (Int) -> Unit) = callback(1)
}

// What Rust calls is declared only in a generated Spec.
@ExpoModule
class PlainExpo : Module() {
    @Rex
    fun <!REX_MEMBER_OUTSIDE_SPEC!>misplaced<!>(): Int = 0

    @RexPin(fingerprint = "0000000000000000", shape = "()I")
    fun <!REX_MEMBER_OUTSIDE_SPEC!>pinned<!>(): Int = 0
}

// A Rex module implements its Spec: what it adds is JavaScript-only.
@RexModule
class RexImplementation : RexChecked() {
    @Rex
    fun <!REX_MEMBER_OUTSIDE_SPEC!>added<!>(): Int = 0

    @Event
    val <!REX_MEMBER_OUTSIDE_SPEC!>onExtra<!> = event<Int>()

    @JS
    fun scripted(): Int = 0
}

@RexModule
<!REX_MODULE_WITHOUT_SPEC!>class Unspecified<!> : Module()
