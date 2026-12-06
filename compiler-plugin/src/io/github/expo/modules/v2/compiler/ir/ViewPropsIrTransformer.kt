package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.BufferChoice
import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.ViewPropsKey
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.descriptors.DescriptorVisibilities
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.ir.IrElement
import org.jetbrains.kotlin.ir.builders.declarations.addValueParameter
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrDeclarationOrigin
import org.jetbrains.kotlin.ir.declarations.IrField
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.declarations.IrValueParameter
import org.jetbrains.kotlin.ir.declarations.IrVariable
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.expressions.IrTypeOperator
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.types.isMarkedNullable
import org.jetbrains.kotlin.ir.types.typeWith
import org.jetbrains.kotlin.ir.util.constructors
import org.jetbrains.kotlin.ir.util.createDispatchReceiverParameter
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.functions
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.util.patchDeclarationParents
import org.jetbrains.kotlin.ir.util.primaryConstructor
import org.jetbrains.kotlin.ir.visitors.IrVisitorVoid
import org.jetbrains.kotlin.ir.visitors.acceptChildrenVoid
import org.jetbrains.kotlin.name.Name
import org.jetbrains.kotlin.util.OperatorNameConventions

/**
 * Fills the decoder the FIR extension declared for a `@ViewProps` class, and adds the members that
 * read and write the props' fields to the class itself (see [ViewPropsDecoderGenerator][
 * io.github.expo.modules.v2.compiler.fir.ViewPropsDecoderGenerator]):
 *
 * ```
 * // In CardProps, whose prop fields stop being final. A prop type with no shared descriptor gets a
 * // static `type$N` field, as a module's function types do (see DescriptorFields):
 * private val type$0: TypeDescriptor = Parametrized(List::class.java, false, arrayOf(STRING), ListConverterFactory)
 *
 * fun applyTouched$ExpoModulesV2(input: ViewPropsInput, defaults: CardProps): CardProps {
 *   val next = super<Cloneable>.clone() as CardProps
 *   var touched = input.nextTouched(0)
 *   while (touched >= 0) {
 *     when (touched) {
 *       0 -> next.title = input.bufferedString(0, this.title, defaults.title)
 *       1 -> next.radius = input.double(1, this.radius, defaults.radius)
 *       2 -> next.tags = input.buffered(2, this.tags, defaults.tags, type$0)
 *     }
 *     touched = input.nextTouched(touched + 1)
 *   }
 *   return next
 * }
 *
 * fun changedMask$ExpoModulesV2(new: CardProps, out: PropsMask) {
 *   if (this.title != new.title) out.set(0)
 *   if (this.radius != new.radius) out.set(1)
 * }
 * ```
 */
class ViewPropsIrTransformer(
  private val context: IrPluginContext,
  private val symbols: SymbolFinder,
  private val poet: TypeDescriptorPoet,
) : IrVisitorVoid() {
  /**
   * How generated code reads a prop from `ViewPropsInput`: the name of the reader. A generic reader
   * converts the value, so it also takes the prop's descriptor, as `TrampolineArguments.next` does.
   */
  private enum class Reader(val functionName: String, val isGeneric: Boolean) {
    DOUBLE("double", false),
    FLOAT("float", false),
    INT("int", false),
    LONG("long", false),
    BOOLEAN("boolean", false),
    BUFFERED_STRING("bufferedString", false),
    BUFFERED("buffered", true),
    SLOT("slot", true),
  }

  private class Prop(
    val index: Int,
    val name: String,
    val field: IrField,
    val type: IrType,
    val buffered: Boolean,
    val reader: Reader,
    /** Whether a change is found by reference, as `ViewPropsInput` does for collections. */
    val comparesByReference: Boolean,
  )

  private val irBuiltIns = context.irBuiltIns

  /** `Int.plus(Int)` */
  private val intPlus by lazy {
    irBuiltIns.intClass.functions.single { function ->
      function.owner.name == OperatorNameConventions.PLUS &&
        function.owner.parameters.singleOrNull { it.kind == IrParameterKind.Regular }?.type == irBuiltIns.intType
    }
  }
  private val policy = TransportPolicy(context, symbols)

  /** The props class's static `type$N` fields, read by its decoder and by `applyTouched`. */
  private val descriptors = DescriptorFields(context, symbols, poet, ViewPropsKey, isStatic = true)

  override fun visitElement(element: IrElement) {
    element.acceptChildrenVoid(this)
  }

  override fun visitClass(declaration: IrClass) {
    declaration.acceptChildrenVoid(this)

    if (!declaration.hasAnnotation(Identifiers.Classes.ViewPropsAnnotation)) {
      return
    }

    val nested = declaration.declarations.filterIsInstance<IrClass>()
    val decoderClass = nested.firstOrNull { it.name == Identifiers.Names.VIEW_PROPS_DECODER_CLASS } ?: return
    val companion = nested.firstOrNull { it.isCompanion } ?: return

    generate(declaration, decoderClass, companion)
  }

  private fun generate(propsClass: IrClass, decoderClass: IrClass, companion: IrClass) {
    val props = propsOf(propsClass)
    // Only the generated code sets them, on a clone that no other thread has seen yet.
    props.forEach { it.field.isFinal = false }

    val applyTouched = addApplyTouched(propsClass, props)
    val changedMask = addChangedMask(propsClass, props)

    val defaultsField = addDefaultsField(propsClass, decoderClass)
    fillDecoderConstructor(propsClass, decoderClass, props)
    fillDefaults(decoderClass, defaultsField)
    fillApplyTouched(decoderClass, applyTouched, defaultsField)
    fillChangedMask(decoderClass, changedMask)
    fillCompanion(decoderClass, companion)
  }

  private fun propsOf(propsClass: IrClass): List<Prop> =
    propsClass.viewProps().mapIndexed { index, (property, field) -> planProp(index, property, field) }

  private fun planProp(index: Int, property: IrProperty, field: IrField): Prop {
    val type = field.type
    val kind = policy.kindOf(type)
    check(kind !in UNSUPPORTED_KINDS) {
      "@ViewProps does not support the prop type ${type.classOrNull?.owner?.kotlinFqName} " +
        "(${property.name}) - a ${kind.name.lowercase()} cannot be held between commits"
    }

    // A scalar crosses raw, unboxed, also when it is nullable: `null` crosses as a reset. The rest
    // ride the buffer as the arguments of a function do.
    val buffered = when (kind) {
      ValueKind.UNBOXED_SCALAR, ValueKind.BOXED_SCALAR -> false
      else -> policy.plan(type, BufferChoice.AUTO, Crossing.INBOUND).buffered
    }

    val reader = when {
      kind == ValueKind.UNBOXED_SCALAR -> when (type.classOrNull?.owner?.kotlinFqName?.asString()) {
        "kotlin.Double" -> Reader.DOUBLE
        "kotlin.Float" -> Reader.FLOAT
        "kotlin.Int" -> Reader.INT
        "kotlin.Long" -> Reader.LONG
        "kotlin.Boolean" -> Reader.BOOLEAN
        else -> error("Unexpected scalar type ${type.classOrNull?.owner?.kotlinFqName}")
      }

      buffered && kind == ValueKind.STRING && !type.isMarkedNullable() -> Reader.BUFFERED_STRING
      buffered -> Reader.BUFFERED
      else -> Reader.SLOT
    }

    return Prop(
      index = index,
      name = property.name.asString(),
      field = field,
      type = type,
      buffered = buffered,
      reader = reader,
      comparesByReference = kind in REFERENCE_KINDS,
    )
  }

  /** `fun applyTouched$ExpoModulesV2(input: ViewPropsInput, defaults: CardProps): CardProps` */
  private fun addApplyTouched(propsClass: IrClass, props: List<Prop>): IrSimpleFunction {
    val propsType = propsClass.defaultType
    val function = declare(propsClass, Identifiers.Names.APPLY_TOUCHED_HELPER, propsType)
    val self = function.dispatchReceiver()
    val input = function.addValueParameter(
      Name.identifier("input"),
      symbols.classes.viewPropsInput.owner.defaultType,
      IrDeclarationOrigin.DEFINED,
    )
    val defaults = function.addValueParameter(Name.identifier("defaults"), propsType, IrDeclarationOrigin.DEFINED)

    val clone = IrSyntheticCallImpl(
      type = irBuiltIns.anyType,
      symbol = symbols.functions.clone,
      superQualifierSymbol = symbols.classes.cloneable,
    ).apply {
      arguments[0] = self.get()
    }
    val next = buildSyntheticVariable(
      parent = function,
      origin = IrDeclarationOrigin.DEFINED,
      name = Name.identifier("next"),
      type = propsType,
    ).apply {
      initializer = IrSyntheticTypeOperatorCallImpl(propsType, IrTypeOperator.CAST, propsType, clone)
    }

    val touched = buildSyntheticVariable(
      parent = function,
      origin = IrDeclarationOrigin.DEFINED,
      name = Name.identifier("touched"),
      type = irBuiltIns.intType,
      isVar = true,
    ).apply {
      initializer = nextTouched(input, int(0))
    }

    // `nextTouched` returns only the indices of props, so the `when` needs no `else`.
    val switch = IrSyntheticWhenImpl(irBuiltIns.unitType).apply {
      for (prop in props) {
        branches += IrSyntheticBranchImpl(
          condition = equals(touched.get(), int(prop.index)),
          result = IrSyntheticSetFieldImpl(
            symbol = prop.field.symbol,
            receiver = next.get(),
            value = read(propsClass, prop, input, current = getField(prop, self), default = getField(prop, defaults)),
            type = irBuiltIns.unitType,
          ),
        )
      }
    }
    // One call after the `when`, not one in each branch.
    val advance = assign(touched, nextTouched(input, plus(touched.get(), int(1))))

    val loop = IrSyntheticWhileLoopImpl(
      type = irBuiltIns.unitType,
      condition = IrSyntheticCallImpl(
        type = irBuiltIns.booleanType,
        symbol = irBuiltIns.greaterOrEqualFunByOperandType.getValue(irBuiltIns.intClass),
      ).apply {
        arguments[0] = touched.get()
        arguments[1] = int(0)
      },
      body = IrSyntheticBlockImpl(type = irBuiltIns.unitType, statements = listOf(switch, advance)),
    )

    function.body = context.irFactory.createSyntheticBlockBody().apply {
      statements += next
      statements += touched
      statements += loop
      statements += IrSyntheticReturnImpl(irBuiltIns.nothingType, function.symbol, next.get())
    }
    function.patchDeclarationParents(propsClass)
    return function
  }

  /** `input.<reader>(index, current, default)`, and `type$N` last for a generic reader. */
  private fun read(
    propsClass: IrClass,
    prop: Prop,
    input: IrValueParameter,
    current: IrExpression,
    default: IrExpression,
  ): IrExpression {
    val generic = prop.reader.isGeneric
    val arguments = listOf(int(prop.index), current, default)
    return callOn(
      function = symbols.functions.viewPropsInput(Name.identifier(prop.reader.functionName)),
      receiver = input.get(),
      arguments = if (generic) arguments + descriptors.read(propsClass, prop.type) else arguments,
      returnType = prop.type,
      typeArguments = if (generic) listOf(prop.type) else emptyList(),
    )
  }

  /** `fun changedMask$ExpoModulesV2(new: CardProps, out: PropsMask)`, called on the old props. */
  private fun addChangedMask(propsClass: IrClass, props: List<Prop>): IrSimpleFunction {
    val function = declare(propsClass, Identifiers.Names.CHANGED_MASK_HELPER, irBuiltIns.unitType)
    val old = function.dispatchReceiver()
    val new = function.addValueParameter(Name.identifier("new"), propsClass.defaultType, IrDeclarationOrigin.DEFINED)
    val out = function.addValueParameter(
      Name.identifier("out"),
      symbols.classes.propsMask.owner.defaultType,
      IrDeclarationOrigin.DEFINED,
    )

    function.body = context.irFactory.createSyntheticBlockBody().apply {
      for (prop in props) {
        val operator = if (prop.comparesByReference) irBuiltIns.eqeqeqSymbol else irBuiltIns.eqeqSymbol
        val same = IrSyntheticCallImpl(irBuiltIns.booleanType, operator).apply {
          arguments[0] = getField(prop, old)
          arguments[1] = getField(prop, new)
        }
        statements += IrSyntheticWhenImpl(irBuiltIns.unitType).apply {
          branches += IrSyntheticBranchImpl(
            condition = not(same),
            result = callOn(symbols.functions.propsMaskSet, out.get(), listOf(int(prop.index))),
          )
        }
      }
    }
    function.patchDeclarationParents(propsClass)
    return function
  }

  /** The decoder's `private val defaults$ExpoModulesV2 = CardProps()`. */
  private fun addDefaultsField(propsClass: IrClass, decoderClass: IrClass): IrField {
    val constructor = propsClass.primaryConstructor
      ?: error("@ViewProps class ${propsClass.name} has no primary constructor")
    return context.irFactory.buildSyntheticField {
      name = Identifiers.Names.DEFAULTS_FIELD
      type = propsClass.defaultType
      visibility = DescriptorVisibilities.PRIVATE
      isFinal = true
      origin = IrDeclarationOrigin.GeneratedByPlugin(ViewPropsKey)
    }.apply {
      parent = decoderClass
      // Every parameter has a default, so the call names none of them.
      initializer = context.irFactory.createSyntheticExpressionBody(
        newInstance(constructor.symbol, emptyList(), propsClass.defaultType),
      )
      decoderClass.declarations.add(0, this)
    }
  }

  /**
   * `<init>() { super(CardProps::class.java, ViewPropSpec("title", AnyType(STRING, true)), ...);
   * <instance initializers>; ViewPropsDecoderRegistry.register(this) }`
   */
  private fun fillDecoderConstructor(propsClass: IrClass, decoderClass: IrClass, props: List<Prop>) {
    val constructor = decoderClass.constructors.singleOrNull() ?: return
    val decoderThis = decoderClass.thisReceiver ?: return
    val specType = symbols.classes.viewPropSpec.owner.defaultType

    val specs = props.map { prop ->
      newInstance(
        symbols.constructors.viewPropSpec,
        listOf(
          poet.string(prop.name),
          newInstance(
            symbols.constructors.anyType,
            listOf(descriptors.read(propsClass, prop.type), poet.boolean(prop.buffered)),
            symbols.classes.anyType.owner.defaultType,
          ),
        ),
        specType,
      )
    }

    val superCall = IrSyntheticDelegatingConstructorCallImpl(
      type = irBuiltIns.unitType,
      symbol = symbols.constructors.generatedViewPropsDecoder,
      typeArgumentsCount = 1,
    ).apply {
      typeArguments[0] = propsClass.defaultType
      val parameters = symbol.owner.parameters.filter { it.kind == IrParameterKind.Regular }
      arguments[parameters[0].indexInParameters] = poet.javaClass(propsClass.defaultType)
      arguments[parameters[1].indexInParameters] = IrSyntheticVarargImpl(
        type = irBuiltIns.arrayClass.typeWith(specType),
        varargElementType = specType,
        elements = specs,
      )
    }

    constructor.body = context.irFactory.createSyntheticBlockBody().apply {
      statements += superCall
      statements += IrSyntheticInstanceInitializerCallImpl(decoderClass.symbol, irBuiltIns.unitType)
      // Registered last, so another thread that finds the decoder finds it fully created.
      statements += callStatic(
        symbols.functions.registerViewPropsDecoder,
        symbols.classes.viewPropsDecoderRegistry,
        listOf(IrSyntheticGetValueImpl(decoderThis.type, decoderThis.symbol)),
      )
    }
  }

  /** `override fun defaults(): CardProps = defaults$ExpoModulesV2` */
  private fun fillDefaults(decoderClass: IrClass, defaultsField: IrField) {
    val function = decoderClass.function(Identifiers.Names.DEFAULTS) ?: return
    function.body = context.irFactory.createSyntheticBlockBody().apply {
      statements += IrSyntheticReturnImpl(
        irBuiltIns.nothingType,
        function.symbol,
        IrSyntheticGetFieldImpl(defaultsField.symbol, defaultsField.type, function.dispatchReceiver().get()),
      )
    }
  }

  /** `override fun applyTouched(base, input) = base.applyTouched$ExpoModulesV2(input, defaults$ExpoModulesV2)` */
  private fun fillApplyTouched(decoderClass: IrClass, helper: IrSimpleFunction, defaultsField: IrField) {
    val function = decoderClass.function(Identifiers.Names.APPLY_TOUCHED) ?: return
    val (base, input) = function.parameters.filter { it.kind == IrParameterKind.Regular }
    val defaults = IrSyntheticGetFieldImpl(defaultsField.symbol, defaultsField.type, function.dispatchReceiver().get())
    function.body = context.irFactory.createSyntheticBlockBody().apply {
      statements += IrSyntheticReturnImpl(
        irBuiltIns.nothingType,
        function.symbol,
        callOn(helper.symbol, base.get(), listOf(input.get(), defaults)),
      )
    }
  }

  /** `override fun changedMask(old, new, out) = old.changedMask$ExpoModulesV2(new, out)` */
  private fun fillChangedMask(decoderClass: IrClass, helper: IrSimpleFunction) {
    val function = decoderClass.function(Identifiers.Names.CHANGED_MASK) ?: return
    val (old, new, out) = function.parameters.filter { it.kind == IrParameterKind.Regular }
    function.body = context.irFactory.createSyntheticBlockBody().apply {
      statements += callOn(helper.symbol, old.get(), listOf(new.get(), out.get()))
    }
  }

  /** `val viewPropsDecoder$ExpoModulesV2 = ViewPropsDecoder$ExpoModulesV2()` */
  private fun fillCompanion(decoderClass: IrClass, companion: IrClass) {
    companion.constructors.singleOrNull()?.let { constructor ->
      if (constructor.body == null) {
        constructor.body = context.irFactory.createSyntheticBlockBody().apply {
          statements += IrSyntheticDelegatingConstructorCallImpl(
            type = irBuiltIns.unitType,
            symbol = irBuiltIns.anyClass.constructors.single(),
          )
          statements += IrSyntheticInstanceInitializerCallImpl(companion.symbol, irBuiltIns.unitType)
        }
      }
    }

    val property = companion.declarations
      .filterIsInstance<IrProperty>()
      .firstOrNull { it.name == Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY }
      ?: return
    val backingField = property.backingField ?: return
    backingField.initializer = context.irFactory.createSyntheticExpressionBody(
      IrSyntheticConstructorCallImpl(decoderClass.defaultType, decoderClass.constructors.single().symbol),
    )
    property.generateDefaultPropertyGetter(context.irFactory)
  }

  private fun declare(owner: IrClass, name: Name, returnType: IrType): IrSimpleFunction =
    owner.addSyntheticFunction {
      this.name = name
      this.returnType = returnType
      visibility = DescriptorVisibilities.PUBLIC
      modality = Modality.FINAL
      origin = IrDeclarationOrigin.GeneratedByPlugin(ViewPropsKey)
    }.apply {
      createDispatchReceiverParameter()
    }

  private fun IrSimpleFunction.dispatchReceiver(): IrValueParameter =
    parameters.single { it.kind == IrParameterKind.DispatchReceiver }

  private fun IrClass.function(name: Name): IrSimpleFunction? =
    declarations.filterIsInstance<IrSimpleFunction>().firstOrNull { it.name == name }

  private fun getField(prop: Prop, receiver: IrValueParameter): IrExpression =
    IrSyntheticGetFieldImpl(prop.field.symbol, prop.type, receiver.get())

  private fun nextTouched(input: IrValueParameter, from: IrExpression): IrExpression =
    callOn(
      symbols.functions.viewPropsInput(Identifiers.Names.NEXT_TOUCHED),
      input.get(),
      listOf(from),
      irBuiltIns.intType,
    )

  /** `left + right`, on `Int`. */
  private fun plus(left: IrExpression, right: IrExpression): IrExpression =
    callOn(intPlus, left, listOf(right), irBuiltIns.intType)

  private fun assign(variable: IrVariable, value: IrExpression): IrExpression =
    IrSyntheticSetValueImpl(irBuiltIns.unitType, variable.symbol, value)

  private fun equals(left: IrExpression, right: IrExpression): IrExpression =
    IrSyntheticCallImpl(irBuiltIns.booleanType, irBuiltIns.eqeqSymbol).apply {
      arguments[0] = left
      arguments[1] = right
    }

  private fun not(value: IrExpression): IrExpression =
    IrSyntheticCallImpl(irBuiltIns.booleanType, irBuiltIns.booleanNotSymbol).apply {
      arguments[0] = value
    }

  private fun int(value: Int): IrExpression = IrSyntheticConstImpl.int(irBuiltIns.intType, value)

  private companion object {
    /** Kinds that hold a live JavaScript value or are no value at all. */
    val UNSUPPORTED_KINDS = setOf(
      ValueKind.UNIT,
      ValueKind.JS_HANDLE,
      ValueKind.TYPED_ARRAY,
      ValueKind.FUNCTION,
    )

    /** Kinds that `ViewPropsInput` compares by reference: comparing them by value costs O(n). */
    val REFERENCE_KINDS = setOf(
      ValueKind.LIST,
      ValueKind.MAP,
      ValueKind.SET,
      ValueKind.COLLECTION,
      ValueKind.ARRAY,
      ValueKind.PRIMITIVE_ARRAY,
    )
  }
}

/**
 * The props of a `@ViewProps` class, in index order: its own properties with a backing field. The
 * decoder and `PropsDiffIrTransformer` both index the props by this list, so they agree.
 */
internal fun IrClass.viewProps(): List<Pair<IrProperty, IrField>> =
  declarations
    .filterIsInstance<IrProperty>()
    .filter { !it.isFakeOverride && !it.isDelegated }
    .mapNotNull { property ->
      property.backingField?.takeIf { !it.isStatic }?.let { property to it }
    }
