package dev.improve.rex

import io.github.expo.modules.v2.JavaScriptThrowable
import kotlin.reflect.KClass

/**
 * Thrown when reading an installed closure property (`#[rex(installed)]`) before Rust has installed it.
 * Carries code `ERR_REX_NOT_INSTALLED` and names both [module] and [member].
 */
class RexNotInstalledException(
  val module: String,
  val member: String,
) : JavaScriptThrowable("'$module.$member' is not installed: Rust has not installed its closures yet") {
  override val code: String = "ERR_REX_NOT_INSTALLED"
}

/**
 * The class that implements a module declared in Rust (REX.md): `@RexModule class CounterModule : CounterSpec()`.
 * It extends the generated [RexSpec] and takes the module's name from it; its overrides carry no annotation. Beside
 * them it may hold what an [io.github.expo.modules.v2.ExpoModule] class may: `@JS` members, views, shared classes.
 * The compiler plugin builds the module definition, trampolines and Rust member table from the Spec.
 *
 * RUNTIME retention: `RexAndroidContext` tells Rex modules from plain Expo ones by it.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.RUNTIME)
annotation class RexModule(
  val classes: Array<KClass<*>> = [],
  val views: Array<KClass<*>> = [],
)

/**
 * A generated Spec: the abstract `Module` a [RexModule] class extends, written by `rex-codegen` from a
 * `#[rex::module]` trait (REX.md, Appendix A). [name] is the module's JavaScript and registry name; [rs] keeps the
 * whole module from JavaScript; [js] keeps Rust from calling it. Every Rust-callable member and event of a module is
 * declared here.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
annotation class RexSpec(val name: String, val rs: Boolean = false, val js: Boolean = false)

/**
 * A member of a generated [RexSpec] that JavaScript and Rust both call: exported to JavaScript exactly like
 * [io.github.expo.modules.v2.JS], and bound by Rust through the module's member table. It may be
 * called from any thread. Written anywhere but a Spec it is an error (`REX_MEMBER_OUTSIDE_SPEC`).
 */
@Target(AnnotationTarget.FUNCTION, AnnotationTarget.PROPERTY)
@Retention(AnnotationRetention.BINARY)
annotation class Rex

/**
 * What the declaration pins for one bound member of a [RexSpec] (REX.md, Appendix A): its [fingerprint], 16
 * lowercase hexadecimal digits the plugin stamps into the member table as given, and its JNI [shape], which the
 * plugin also derives from the Kotlin types and must equal (`REX_SPEC_TRANSPORT`). A property pins each accessor
 * (`@get:RexPin`, `@set:RexPin`); an event pins a fingerprint only.
 */
@Target(
  AnnotationTarget.FUNCTION,
  AnnotationTarget.PROPERTY,
  AnnotationTarget.PROPERTY_GETTER,
  AnnotationTarget.PROPERTY_SETTER,
)
@Retention(AnnotationRetention.BINARY)
annotation class RexPin(val fingerprint: String, val shape: String = "")

/**
 * A union Kotlin and Rust pass by case index, as a Rust `enum` with data: an `@Union` without
 * JavaScript's rules. Its cases may be ones JavaScript could not tell apart (two that carry the same
 * fields, or the same type) and a case's single value may be nullable, because Rust names the case.
 *
 * JavaScript can't pass one. A member or event exposed to JavaScript whose types reach a `@RexUnion`
 * is a compile error: mark it [RS]. Its codec, variants and case order are `@Union`'s.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
annotation class RexUnion

/**
 * A member or `@Event` of a [RexSpec] that only Rust calls or hears: JavaScript does not see it, and no TypeScript
 * is generated for it. Its types may then reach a [RexUnion]. Stands alone, not beside `@Rex`.
 */
@Target(AnnotationTarget.FUNCTION, AnnotationTarget.PROPERTY)
@Retention(AnnotationRetention.BINARY)
annotation class RS