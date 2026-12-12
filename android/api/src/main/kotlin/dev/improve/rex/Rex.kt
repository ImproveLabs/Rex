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

/**
 * A union Kotlin and Rust pass by case index, as a Rust `enum` with data: an `@Union` without
 * JavaScript's rules. Its cases may be ones JavaScript could not tell apart (two that carry the same
 * fields, or the same type) and a case's single value may be nullable, because Rust names the case.
 *
 * JavaScript can't pass one. A member or event exposed to JavaScript whose types reach a `@RexUnion`
 * is a compile error: mark it [RustOnly]. Its codec, variants and case order are `@Union`'s.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
annotation class RexUnion

/**
 * A `@Rex` member or `@Event` of a `@RexModule` that only Rust calls or hears: JavaScript does not
 * see it, and no TypeScript is generated for it. Its types may then reach a [RexUnion].
 */
@Target(AnnotationTarget.FUNCTION, AnnotationTarget.PROPERTY)
@Retention(AnnotationRetention.BINARY)
annotation class RustOnly
