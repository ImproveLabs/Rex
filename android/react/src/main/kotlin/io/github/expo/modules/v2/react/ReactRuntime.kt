package io.github.expo.modules.v2.react

import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.turbomodule.core.interfaces.CallInvokerHolder
import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.ExpoContext
import io.github.expo.kolibri.NativePointer
import io.github.expo.modules.v2.async.AsyncContext
import io.github.expo.modules.v2.jsi.AttachedRuntime
import io.github.expo.modules.v2.jsi.JavaScriptRuntime
import io.github.expo.modules.v2.modules.ModuleRegistry

/**
 * A [JavaScriptRuntime] attached to the `jsi::Runtime` React Native created.
 *
 * The desktop counterpart (`io.github.expo.modules.v2.testsupport.HermesRuntime`) creates a VM and owns it. Here
 * the host owns it, so this class borrows the address React Native exposes through
 * `ReactContext.javaScriptContextHolder` and never frees the runtime - only the C++ object that
 * wraps it.
 *
 * Construct it on React Native's JS thread: a `jsi::Runtime` is thread-affine and installing the
 * module host object touches the global object.
 *
 * @param context the app this runtime belongs to. Modules and shared objects reach its
 * [ReactApplicationContext] through the [io.github.expo.modules.v2.ExpoObject.reactContext]
 * extension.
 * @param ownsContext whether [close] closes [context] too.
 * @param globalName the global the modules are installed under. When it already holds an object, as
 * `globalThis.expo` does once `expo-modules-core` is installed, the modules join that namespace:
 * `expo.modules` then serves the classic Expo modules first and these after them, so JavaScript
 * reaches both through `requireNativeModule`.
 */
@CalledFromNative(by = "expo-modules-v2-react/ReactRuntime.h")
class ReactRuntime private constructor(
  // Any context: a ReactExpoContext of this app, or one a host shares across React hosts (Rex).
  context: ExpoContext,
  /** The React Native app this runtime belongs to. */
  val reactContext: ReactApplicationContext,
  ownsContext: Boolean,
  jsRuntimePointer: Long,
  asyncContext: AsyncContext,
  globalName: String,
) : JavaScriptRuntime(
  asyncContext,
  NativePointer(nativeCreate(jsRuntimePointer, context.moduleRegistry, asyncContext, globalName,
    requireNotNull(reactContext.getJSCallInvokerHolder()))),
  context,
  ownsContext,
) {
  companion object {
    const val DEFAULT_GLOBAL_NAME = AttachedRuntime.DEFAULT_GLOBAL_NAME

    init {
      ExpoModulesV2React.ensureLoaded()
    }

    /**
     * Attaches a runtime to [reactContext] and returns it, or throws when React Native exposes no
     * runtime (which happens if this runs before the context is initialized).
     *
     * MUST run on the JS thread. The caller has to keep the returned handle reachable for as long
     * as JavaScript can reach the installed modules: the handle owns the native runtime through
     * kolibri's cleaner, so dropping it frees the C++ object out from under the host object.
     *
     * The runtime serves the modules of its context. Pass [context], with its registry already
     * filled, to share its modules and shared objects with other runtimes of the same app; it must
     * wrap [reactContext], and it stays the caller's to close. When null, the runtime creates a
     * context of its own, with an empty registry, and closes it with itself.
     *
     * To join the namespace of another module system, attach after it installed that namespace. A
     * system that installs later may replace the namespace this runtime created.
     */
    fun attach(
      reactContext: ReactApplicationContext,
      globalName: String = DEFAULT_GLOBAL_NAME,
      context: ExpoContext? = null,
    ): ReactRuntime {
      val holder = requireNotNull(reactContext.javaScriptContextHolder) {
        "ReactContext.javaScriptContextHolder is null - there is no jsi::Runtime to attach to"
      }
      val pointer = holder.get()
      require(pointer != 0L) { "ReactContext.javaScriptContextHolder holds a null runtime" }
      return attach(reactContext, pointer, globalName, context)
    }

    /**
     * Like [attach], for the `jsi::Runtime` at [runtimePointer] - as an [ExpoBindingsInstaller] gets
     * it, on the JS thread before the bundle runs, when `ReactContext.javaScriptContextHolder` may not
     * be set yet.
     */
    fun attach(
      reactContext: ReactApplicationContext,
      runtimePointer: Long,
      globalName: String = DEFAULT_GLOBAL_NAME,
      context: ExpoContext? = null,
    ): ReactRuntime {
      require(context !is ReactExpoContext || context.reactContext === reactContext) {
        "The ReactExpoContext wraps a different ReactApplicationContext than the one to attach to"
      }
      require(runtimePointer != 0L) { "A null jsi::Runtime cannot be attached to" }

      val scheduler = ReactJSScheduler(reactContext)
      val runtime = ReactRuntime(
        context = context ?: ReactExpoContext(reactContext),
        reactContext = reactContext,
        ownsContext = context == null,
        jsRuntimePointer = runtimePointer,
        asyncContext = AsyncContext(scheduler),
        globalName = globalName,
      )
      // Only possible after the runtime exists, and required before the first async export settles.
      scheduler.drainMicrotasks = { runtime.drainMicrotasks() }
      return runtime
    }

    /**
     * Allocates the native runtime around the `jsi::Runtime` at [jsRuntimePointer] and returns the
     * address of its C++ object. It keeps global references to [registry] and [asyncContext], the
     * same way the Hermes runtime does.
     */
    @JvmStatic
    private external fun nativeCreate(
      jsRuntimePointer: Long,
      registry: ModuleRegistry,
      asyncContext: AsyncContext,
      globalName: String,
      invoker: CallInvokerHolder,
    ): Long
  }
}
