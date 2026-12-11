package io.github.expo.modules.v2.react

import android.app.Activity
import android.content.Context
import com.facebook.react.bridge.ReactApplicationContext
import io.github.expo.modules.v2.ExpoObject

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
    return (context as? ReactExpoContext)?.reactContext ?: error(
      "${javaClass.name} belongs to a ${context.javaClass.name}, which has no " +
        "ReactApplicationContext",
    )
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
