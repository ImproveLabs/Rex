// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.TypedArray
import io.github.expo.modules.v2.jsi.JavaScriptObject
import io.github.expo.modules.v2.jsi.JavaScriptValue
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

@ExpoSharedObject
class RexHandle : SharedObject()

class Canvas

@ExpoSharedObject
class CanvasRef(canvas: Canvas) : SharedRef<Canvas>(canvas)

@RexModule
class RexChecked : Module() {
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

    @Rex
    suspend fun <!REX_MEMBER_WITH_JS_ONLY_TYPE!>refLater<!>(): SharedRef<Canvas> = TODO()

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

@ExpoModule
class PlainExpo : Module() {
    @Rex
    fun <!REX_MEMBER_OUTSIDE_REX_MODULE!>misplaced<!>(): Int = 0
}
