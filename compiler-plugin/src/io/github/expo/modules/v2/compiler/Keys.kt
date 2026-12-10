package io.github.expo.modules.v2.compiler

import org.jetbrains.kotlin.GeneratedDeclarationKey
import org.jetbrains.kotlin.ir.expressions.IrStatementOrigin

object RecordKey : GeneratedDeclarationKey()

object UnionKey : GeneratedDeclarationKey()

object ViewPropsKey : GeneratedDeclarationKey()

/** Marks the nested definition objects of modules, views and shared objects. */
object ExpoDefinitionKey : GeneratedDeclarationKey()

/** Marks everything this transformer adds, so a box-test dump can single it out. */
object JSModuleKey : GeneratedDeclarationKey()

/** Marks the hint interface a compiled `@ExpoModule` leaves in `io.github.expo.modules.v2.hints`. */
object ModuleHintKey : GeneratedDeclarationKey()

/** Marks a compilation's index of its shared object, record and union classes, and its per-file lookups. */
object ExpoTypeIndexKey : GeneratedDeclarationKey()

/**
 * Marks the `mapOf(...)` the plugin puts where a `discoveredExpoPackages()` call was, and the
 * `listOf(...)`s of modules and type indexes inside what it expands.
 */
object ModuleDiscoveryOrigin : IrStatementOrigin {
  override val debugName: String
    get() = "MODULE_DISCOVERY"

  override fun toString(): String = debugName
}

/**
 * Marks the `diff.changed(index)` the plugin puts where a `diff.changed(CardProps::title)` call was.
 */
object PropsDiffOrigin : IrStatementOrigin {
  override val debugName: String
    get() = "PROPS_DIFF"

  override fun toString(): String = debugName
}

/**
 * Marks the `EventSupport.bind(...)` call the plugin wraps an `@Event` property's initializer in.
 * The property itself is the user's, so the call carries the mark that lets a box-test dump show
 * what the plugin changed.
 */
object EventBindingOrigin : IrStatementOrigin {
  override val debugName: String
    get() = "EVENT_BINDING"

  override fun toString(): String = debugName
}
