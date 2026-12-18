package io.github.expo.modules.v2.converters

/**
 * A function handed to a function-typed parameter by a caller other than JavaScript (Rexc: a Rust
 * closure). [FunctionConverter] lets it build the lambda the parameter declares, so one module
 * source serves both callers: `fun onKey(handler: (KeyEvent) -> Boolean)` receives the same plain
 * lambda type either way.
 */
interface ForeignFunction {
  fun toLambda(signature: FunctionSignature): Function<Any?>
}

/** What a function-typed parameter declares, with the converters its arguments and result use. */
class FunctionSignature internal constructor(
  internal val params: Array<TypeConverter<Any>>,
  internal val returns: TypeConverter<Any>,
  val returnsUnit: Boolean,
  /** `(A) -> Promise<R>`: the lambda hands back a promise that settles later. */
  val returnsPromise: Boolean,
  /** `suspend (A) -> R`. */
  val isSuspend: Boolean,
) {
  val arity: Int get() = params.size
}
