package dev.improve.rex

import android.app.Activity
import android.app.Application
import android.content.Context
import io.github.expo.modules.v2.ExpoContext
import io.github.expo.modules.v2.react.AndroidExpoContext

/**
 * The context Rex creates the modules in on Android: the [Application] from process start, and the
 * activity in front from [Application.ActivityLifecycleCallbacks], with no React Native involved.
 * Every React host serves the same instances ([sharedInstance]; each host keeps its own context for
 * its plain `@ExpoModule`s), so one instance of each `@RexModule` serves Rust and all React hosts, and
 * `androidContext` / `currentActivity` work the same with and without React. It touches nothing of
 * React Native, so starting it loads neither React Native nor the JSI bridge.
 *
 * Create it in `Application.onCreate`, before any activity. Activity tracking is [RexActivities]'s: per-activity
 * module state uses [perActivity].
 */
class RexAndroidContext(private val application: Application) : ExpoContext(), AndroidExpoContext {
  init {
    RexActivities.install(application)
  }

  override val androidContext: Context
    get() = application

  override val currentActivity: Activity?
    get() = RexActivities.currentActivity

  // Rust and every React host serve the same module instances: another registry that registers one
  // leaves it bound here, and only this context destroys it.
  override val sharesModules: Boolean
    get() = true

  override fun close() {
    if (current?.context === this) current = null
    super.close()
  }

  companion object {
    /**
     * Starts Rex for the app: creates every module in [modules] in a [RexAndroidContext], and makes
     * that context the one every React host attaches to.
     *
     * Call it once in each process that uses Rex: `Application.onCreate` runs in every process of the app, and a
     * service in its own `android:process` (no activity, no JavaScript) starts its own host here like the main
     * process does. Processes share nothing; a member that needs what the process lacks throws a coded error
     * (`requireCurrentActivity()`: `ERR_NO_ACTIVITY`; `reactContext`: `ERR_NO_REACT_CONTEXT`).
     */
    fun start(application: Application, modules: List<Class<out io.github.expo.modules.v2.Module>>): RexHost {
      lateinit var context: RexAndroidContext
      // Only the @RexModule classes: a plain @ExpoModule stays per React host, as in stock Expo.
      val rexModules = modules.filter { it.isAnnotationPresent(RexModule::class.java) }
      val host = RexHost.start(rexModules) { RexAndroidContext(application).also { context = it } }
      current = host
      return host
    }

    /** The host [start] created, while it is open. */
    @Volatile
    @JvmStatic
    var current: RexHost? = null
      private set

    /**
     * The Rex instance of [type] for a React host to register, or null when [type] is not a
     * @RexModule or Rex has not started: the host then creates its own, as stock Expo does.
     */
    @JvmStatic
    fun sharedInstance(type: Class<*>): io.github.expo.modules.v2.Module? = current?.instance(type)
  }
}
