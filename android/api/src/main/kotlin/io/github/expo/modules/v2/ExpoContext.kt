package io.github.expo.modules.v2

import io.github.expo.modules.v2.logging.platformLogger
import io.github.expo.modules.v2.modules.ModuleRegistry

open class ExpoContext : AutoCloseable {
  val moduleRegistry: ModuleRegistry = ModuleRegistry(this)

  /**
   * Whether this context owns modules other contexts also serve (Rex's process-wide context). Such a
   * module stays bound here when another registry registers it, and only this context destroys it.
   */
  open val sharesModules: Boolean
    get() = false

  /** Set by [close]. An object bound to a closed context is free to be bound to another one. */
  @Volatile
  var isClosed: Boolean = false
    private set

  /** Set when [close] starts, so a second call does nothing. Guarded by `this`. */
  private var isClosing = false

  fun <T : Module> module(type: Class<T>): T? =
    if (isClosed) {
      null
    } else {
      moduleRegistry.module(type)
    }

  override fun close() {
    synchronized(this) {
      if (isClosing) {
        return
      }
      isClosing = true
    }

    for (module in moduleRegistry.modules()) {
      // A module this context only borrowed from a sharing context outlives it.
      if (module.contextOrNull?.let { it !== this && it.sharesModules } == true) continue
      try {
        module.onDestroy()
      } catch (throwable: Throwable) {
        platformLogger.error("onDestroy of ${module.javaClass.name} failed", throwable)
      }
    }
    isClosed = true
  }
}

inline fun <reified T : Module> ExpoContext.module(): T? = module(T::class.java)
