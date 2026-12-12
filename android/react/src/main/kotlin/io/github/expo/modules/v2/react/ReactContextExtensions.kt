package io.github.expo.modules.v2.react

import android.app.Activity
import android.content.Context
import com.facebook.react.bridge.ReactApplicationContext
import io.github.expo.modules.v2.ExpoObject
import io.github.expo.modules.v2.JavaScriptThrowable

/**
 * The [ReactApplicationContext] of the app this module or shared object belongs to. Throws when
 * the object has no context yet, when that context is closed, or when it is not a
 * [ReactExpoContext].
 *
 * See [ExpoObject.context] for when an object gets its context.
 */
val ExpoObject.reactContext: ReactApplicationContext
  get() {
    val context = context
    return (context as? ReactExpoContext)?.reactContext ?: throw NoReactContextException(javaClass.name, context.javaClass.name)
  }

/**
 * A member needs React Native's context, and its module or object belongs to another: a Rex host's modules always do
 * (`RexAndroidContext`, in any process, with or without JavaScript), and a process that starts no React host - a
 * service's own process - has no React context at all. Rust and JavaScript see the code `ERR_NO_REACT_CONTEXT`.
 */
class NoReactContextException(owner: String, context: String) : JavaScriptThrowable(
  "$owner needs React Native's context, and belongs to a $context, which is not one (a Rex host's modules never " +
    "are, and a process that starts no React host has none). Use androidContext for the app's Context, " +
    "reactContextOrNull to work without one, or a plain @ExpoModule for what only a React host may do",
) {
  override val code: String get() = "ERR_NO_REACT_CONTEXT"
}

/** Like [reactContext], but null instead of throwing. */
val ExpoObject.reactContextOrNull: ReactApplicationContext?
  get() = (contextOrNull as? ReactExpoContext)?.reactContext

/**
 * The Android [Context] of the app this module or shared object belongs to, from its
 * [AndroidExpoContext]: the React context, or the Application when a host such as Rex owns the
 * module with or without React Native.
 */
val ExpoObject.androidContext: Context
  get() {
    val context = context
    return (context as? AndroidExpoContext)?.androidContext ?: error(
      "${javaClass.name} belongs to a ${context.javaClass.name}, which has no Android Context",
    )
  }

val ExpoObject.androidContextOrNull: Context?
  get() = (contextOrNull as? AndroidExpoContext)?.androidContext

/** The activity in front, or null when there is none. */
val ExpoObject.currentActivity: Activity?
  get() = (contextOrNull as? AndroidExpoContext)?.currentActivity
