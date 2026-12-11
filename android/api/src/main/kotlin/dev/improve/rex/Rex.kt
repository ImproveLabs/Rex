package dev.improve.rex

import kotlin.reflect.KClass

/**
 * A module JavaScript and Rust both call: everything [io.github.expo.modules.v2.ExpoModule] is, with
 * the same parameters. The compiler plugin treats the two annotations alike, so a module definition,
 * trampolines, record codecs, discovery hints and package membership are generated the same way.
 *
 * Members marked [Rex] are reachable from Rust as well as JavaScript; members marked
 * [io.github.expo.modules.v2.JS] stay JavaScript-only.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.RUNTIME)
annotation class RexModule(
  val name: String = "",
  val classes: Array<KClass<*>> = [],
  val views: Array<KClass<*>> = [],
)

/**
 * A member JavaScript and Rust both call. Exported to JavaScript exactly like
 * [io.github.expo.modules.v2.JS], and in addition listed in the Rust manifest and callable through
 * the Rex C ABI.
 *
 * A `@Rex` member promises what Rust's side needs: it may be called from any thread, concurrently
 * with JavaScript's calls, and never needs the JavaScript thread. Its signature may not use a
 * JavaScript-only type (the compiler reports one and points at `@JS`).
 *
 * RUNTIME retention: the Rex host reads it with plain Java reflection, once per module, to tell
 * `@Rex` members from `@JS` ones. The compiler plugin itself only needs BINARY.
 */
@Target(AnnotationTarget.FUNCTION, AnnotationTarget.PROPERTY)
@Retention(AnnotationRetention.RUNTIME)
annotation class Rex(
  /** Export name; defaults to the member's own name, as `@JS` does. */
  val name: String = "",
)
