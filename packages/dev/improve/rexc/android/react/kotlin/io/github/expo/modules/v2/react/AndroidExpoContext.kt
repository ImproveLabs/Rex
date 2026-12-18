package io.github.expo.modules.v2.react

import android.app.Activity
import android.content.Context

/**
 * What an Android context gives its modules, with or without React Native: the app's [Context] and
 * the activity in front. [ReactExpoContext] implements it from its `ReactApplicationContext`; a host
 * that creates the modules before any React host (Rexc) implements it from the `Application` and
 * the activity lifecycle. [androidContext] and [currentActivity] on a module read it.
 */
interface AndroidExpoContext {
  val androidContext: Context
  val currentActivity: Activity?
}
