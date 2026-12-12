package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.symbols.IrClassSymbol
import org.jetbrains.kotlin.ir.symbols.IrConstructorSymbol
import org.jetbrains.kotlin.ir.symbols.IrSimpleFunctionSymbol
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.types.isMarkedNullable
import org.jetbrains.kotlin.ir.util.constructors
import org.jetbrains.kotlin.ir.util.functions
import org.jetbrains.kotlin.name.ClassId
import org.jetbrains.kotlin.name.FqName
import org.jetbrains.kotlin.name.Name

class SymbolFinder(private val context: IrPluginContext) {
  val classes = Classes()
  val constructors = Constructors()
  val functions = Functions()

  private fun clazz(classId: ClassId): IrClassSymbol =
    context.referenceClass(classId)
      ?: error("$classId not found - is io.github.expo.modules.v2:api on the compile classpath?")

  inner class Classes internal constructor() {
    /** `interface RecordCodec<T : Record>` */
    val recordCodec: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordCodec) }

    /** `class RecordSchema(name, bufferSafe, vararg fields)` */
    val recordSchema: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordSchema) }

    /** `data class RecordField(name, type, isOptional)` */
    val recordField: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordField) }

    /** `object RecordRegistry` */
    val recordRegistry: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordRegistry) }

    /** `class UnionSchema(name, bufferSafe, vararg variants)` */
    val unionSchema: IrClassSymbol by lazy { clazz(Identifiers.Classes.UnionSchema) }

    /** `class UnionVariant(name, tag, type)` */
    val unionVariant: IrClassSymbol by lazy { clazz(Identifiers.Classes.UnionVariant) }

    /** `object UnionRegistry` */
    val unionRegistry: IrClassSymbol by lazy { clazz(Identifiers.Classes.UnionRegistry) }

    /** `class UnionValue(index, payload)` - the JNI slot a union crosses in. */
    val unionValue: IrClassSymbol by lazy { clazz(Identifiers.Classes.UnionValue) }

    val sharedObjectRegistry: IrClassSymbol by lazy {
      clazz(Identifiers.Classes.SharedObjectRegistry)
    }

    /** `interface RecordReader` */
    val recordReader: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordReader) }

    /** `interface RecordWriter` */
    val recordWriter: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordWriter) }

    /** `sealed interface TypeDescriptor` */
    val typeDescriptor: IrClassSymbol by lazy { clazz(Identifiers.Classes.TypeDescriptor) }

    /** `sealed interface TypeDescriptor.ObjectLike` */
    val typeDescriptorObjectLike: IrClassSymbol by lazy {
      clazz(Identifiers.Classes.TypeDescriptorObjectLike)
    }

    /** `class TypeDescriptor.Simple(javaClass, isNullable)` */
    val typeDescriptorSimple: IrClassSymbol by lazy {
      clazz(Identifiers.Classes.TypeDescriptorSimple)
    }

    /** `interface Record`, which the plugin adds to every `@Record` class. */
    val recordInterface: IrClassSymbol by lazy { clazz(Identifiers.Classes.RecordInterface) }

    private val converterFactories = mutableMapOf<String, IrClassSymbol?>()

    /**
     * The converter factory object [simpleName], or `null` when the runtime on the classpath has
     * none - an older one, or a platform without the type, such as `AndroidUriConverterFactory` off
     * Android.
     */
    fun converterFactory(simpleName: String): IrClassSymbol? =
      converterFactories.getOrPut(simpleName) {
        context.referenceClass(Identifiers.Classes.converterFactory(simpleName))
      }

    /** `object CommonDescriptors` */
    val commonDescriptors: IrClassSymbol by lazy { clazz(Identifiers.Classes.CommonDescriptors) }

    /** `abstract class Module` */
    val module: IrClassSymbol by lazy { clazz(Identifiers.Classes.Module) }

    /** `class ModuleBuilder` */
    val moduleBuilder: IrClassSymbol by lazy { clazz(Identifiers.Classes.ModuleBuilder) }

    /** `class ExpoPackage(modules: List<Class<out Module>>)` */
    val expoPackage: IrClassSymbol by lazy { clazz(Identifiers.Classes.ExpoPackage) }

    /** `class Pair<out A, out B>(first: A, second: B)` */
    val pair: IrClassSymbol by lazy { clazz(Identifiers.Classes.Pair) }


    /** `abstract class SharedObject` */
    val sharedObject: IrClassSymbol by lazy { clazz(Identifiers.Classes.SharedObject) }

    /** `abstract class SharedRef<T : Any>(ref: T)` */
    val sharedRef: IrClassSymbol by lazy { clazz(Identifiers.Classes.SharedRef) }

    /** `sealed class TypedArray`, and each kind of it, such as `Float32Array`. */
    val typedArray: IrClassSymbol by lazy { clazz(Identifiers.Classes.TypedArray) }

    /** `class JavaScriptObject` - the JNI slot a `TypedArray` crosses in. */
    val javaScriptObject: IrClassSymbol by lazy { clazz(Identifiers.Classes.JavaScriptObject) }

    /** `class JavaScriptFunction` - the JNI slot a lambda parameter crosses in. */
    val javaScriptFunction: IrClassSymbol by lazy { clazz(Identifiers.Classes.JavaScriptFunction) }

    /** `class Event<T>` - what `event<T>(...)` returns. */
    val event: IrClassSymbol by lazy { clazz(Identifiers.Classes.Event) }

    /** `object EventSupport` */
    val eventSupport: IrClassSymbol by lazy { clazz(Identifiers.Classes.EventSupport) }

    /** `class AnyType(descriptor, useBuffer)` */
    val anyType: IrClassSymbol by lazy { clazz(Identifiers.Classes.AnyType) }

    /** `annotation class CalledFromNative(by: String = "")`, from kolibri. */
    val calledFromNative: IrClassSymbol by lazy {
      clazz(Identifiers.Classes.CalledFromNativeAnnotation)
    }

    /** `object Trampoline` */
    val trampoline: IrClassSymbol by lazy { clazz(Identifiers.Classes.Trampoline) }

    /** `sealed interface TrampolineArguments` */
    val trampolineArguments: IrClassSymbol by lazy { clazz(Identifiers.Classes.TrampolineArguments) }

    /** `object Bridge` */
    val bridge: IrClassSymbol by lazy { clazz(Identifiers.Classes.Bridge) }

    /** `class Promise<T>` */
    val promise: IrClassSymbol by lazy { clazz(Identifiers.Classes.Promise) }

    /** `class PromiseHandle` */
    val promiseHandle: IrClassSymbol by lazy { clazz(Identifiers.Classes.PromiseHandle) }

    /** `abstract class GeneratedViewPropsDecoder<P>(propsClass, vararg props)` */
    val generatedViewPropsDecoder: IrClassSymbol by lazy { clazz(Identifiers.Classes.GeneratedViewPropsDecoder) }

    /** `object ViewPropsDecoderRegistry` */
    val viewPropsDecoderRegistry: IrClassSymbol by lazy { clazz(Identifiers.Classes.ViewPropsDecoderRegistry) }

    /** `class ViewPropSpec(name, type)` */
    val viewPropSpec: IrClassSymbol by lazy { clazz(Identifiers.Classes.ViewPropSpec) }

    /** `class ViewPropsInput` - what a generated `applyTouched` reads the props of a commit from. */
    val viewPropsInput: IrClassSymbol by lazy { clazz(Identifiers.Classes.ViewPropsInput) }

    /** `class PropsMask` */
    val propsMask: IrClassSymbol by lazy { clazz(Identifiers.Classes.PropsMask) }

    /** `abstract class ViewType(jsName, decoder)` */
    val viewType: IrClassSymbol by lazy { clazz(Identifiers.Classes.ViewType) }

    /** `kotlin.Cloneable`, whose `clone` copies the props a commit is built on. */
    val cloneable: IrClassSymbol by lazy { clazz(Identifiers.Classes.Cloneable) }

    /** `java.lang.Class` */
    val javaLangClass: IrClassSymbol by lazy { clazz(ClassId.topLevel(FqName("java.lang.Class"))) }

    /** `object TypeDescriptor.Int`, `class TypeDescriptor.IntArray`, … */
    fun descriptor(classId: ClassId): IrClassSymbol = clazz(classId)
  }

  inner class Constructors internal constructor() {
    /** `RecordSchema(name, bufferSafe, vararg fields)` */
    val recordSchema: IrConstructorSymbol by lazy { classes.recordSchema.constructors.single() }

    /** `RecordField(name, type, isOptional)` */
    val recordField: IrConstructorSymbol by lazy { classes.recordField.constructors.single() }

    /** `UnionSchema(name, bufferSafe, vararg variants)` */
    val unionSchema: IrConstructorSymbol by lazy { classes.unionSchema.constructors.single() }

    /** `UnionVariant(name, tag, type)` */
    val unionVariant: IrConstructorSymbol by lazy { classes.unionVariant.constructors.single() }

    /** `TypeDescriptor.Simple(javaClass, isNullable)`: the registry picks the converter. */
    val simpleDescriptor: IrConstructorSymbol by lazy {
      classes.typeDescriptorSimple.constructorWith(regularParameters = 2)
    }

    /** `TypeDescriptor.Simple(javaClass, isNullable, factory)`, or `null` on an older runtime. */
    val simpleDescriptorWithFactory: IrConstructorSymbol? by lazy {
      classes.typeDescriptorSimple.constructorWithOrNull(
        regularParameters = 3,
        lastParameter = "SimpleConverterFactory",
      )
    }

    /** `TypeDescriptor.Simple(javaClass, isNullable, converter)`, or `null` on an older runtime. */
    val simpleDescriptorWithConverter: IrConstructorSymbol? by lazy {
      classes.typeDescriptorSimple.constructorWithOrNull(
        regularParameters = 3,
        lastParameter = "TypeConverter",
      )
    }

    /** `TypeDescriptor.Parametrized(javaClass, isNullable, params)`: the registry picks. */
    val parametrizedDescriptor: IrConstructorSymbol by lazy {
      parametrizedClass.constructorWith(regularParameters = 3)
    }

    /** `TypeDescriptor.Parametrized(javaClass, isNullable, params, factory)`, or `null`. */
    val parametrizedDescriptorWithFactory: IrConstructorSymbol? by lazy {
      parametrizedClass.constructorWithOrNull(regularParameters = 4)
    }

    private val parametrizedClass: IrClassSymbol by lazy {
      classes.descriptor(Identifiers.Classes.TypeDescriptorParametrized)
    }

    private fun IrClassSymbol.constructorWith(regularParameters: Int): IrConstructorSymbol =
      constructorWithOrNull(regularParameters)
        ?: error("${owner.name} has no constructor with $regularParameters parameters")

    /**
     * The constructor with [regularParameters] parameters - and, when given, whose last one is of
     * the class named [lastParameter], for overloads of the same length.
     */
    private fun IrClassSymbol.constructorWithOrNull(
      regularParameters: Int,
      lastParameter: String? = null,
    ): IrConstructorSymbol? =
      constructors.singleOrNull { constructor ->
        val regular = constructor.owner.parameters.filter { it.kind == IrParameterKind.Regular }
        val last = regular.lastOrNull()?.type?.classOrNull?.owner?.name?.asString()
        regular.size == regularParameters && (lastParameter == null || last == lastParameter)
      }

    /** `TypeDescriptor.Function(params, returns, isSuspend, isNullable)` */
    val functionDescriptor: IrConstructorSymbol by lazy {
      descriptor(Identifiers.Classes.TypeDescriptorFunction)
    }

    /** `AnyType(descriptor, useBuffer)` */
    val anyType: IrConstructorSymbol by lazy { classes.anyType.constructors.single() }

    /**
     * `ExpoPackage(modules)`: the primary constructor, so a secondary one added later for binary
     * compatibility does not make this ambiguous.
     */
    val expoPackage: IrConstructorSymbol by lazy {
      classes.expoPackage.constructors.single { it.owner.isPrimary }
    }

    /** `GeneratedViewPropsDecoder(propsClass, vararg props)` */
    val generatedViewPropsDecoder: IrConstructorSymbol by lazy {
      classes.generatedViewPropsDecoder.constructors.single()
    }

    /** `ViewType(jsName, decoder)` */
    val viewType: IrConstructorSymbol by lazy { classes.viewType.constructors.single() }

    /** `ViewPropSpec(name, type)` */
    val viewPropSpec: IrConstructorSymbol by lazy { classes.viewPropSpec.constructors.single() }

    /** `Pair(first, second)` */
    val pair: IrConstructorSymbol by lazy { classes.pair.constructors.single() }

    /** `TypeDescriptor.IntArray(isNullable)` and its siblings */
    fun descriptor(classId: ClassId): IrConstructorSymbol =
      classes.descriptor(classId).constructors.single()
  }

  inner class Functions internal constructor() {
    private val leafConverters = mutableMapOf<String, IrSimpleFunctionSymbol?>()

    /**
     * The leaf converter function [name], such as `urlConverter`, or `null` when the runtime on the
     * classpath has none - an older one, or a platform without the type, such as
     * `androidUriConverter` off Android.
     */
    fun leafConverter(name: String): IrSimpleFunctionSymbol? =
      leafConverters.getOrPut(name) {
        context.referenceFunctions(Identifiers.Callables.leafConverter(name)).singleOrNull()
      }

    /** `SharedObjectRegistry.reserve(sharedClass): Int` */
    val reserveSharedClass: IrSimpleFunctionSymbol by lazy {
      classes.sharedObjectRegistry.functions.single {
        it.owner.name == Identifiers.Names.RESERVE_SHARED_CLASS
      }
    }

    /** `SharedObjectRegistry.register(jsName, sharedClass, definition, reportsMemoryPressure): Int` */
    val registerSharedClass: IrSimpleFunctionSymbol by lazy {
      classes.sharedObjectRegistry.functions.single {
        it.owner.name == Identifiers.Names.REGISTER_SHARED_CLASS &&
            it.owner.parameters.any { parameter -> parameter.type.classOrNull == classes.moduleBuilder }
      }
    }

    val register: IrSimpleFunctionSymbol by lazy {
      classes.recordRegistry.functions.single { it.owner.name == Identifiers.Names.REGISTER }
    }

    /** `UnionRegistry.register(codec)` */
    val registerUnion: IrSimpleFunctionSymbol by lazy {
      classes.unionRegistry.functions.single { it.owner.name == Identifiers.Names.REGISTER }
    }

    /** `noSuchVariant(union, index): Nothing` */
    val noSuchVariant: IrSimpleFunctionSymbol by lazy {
      context.referenceFunctions(Identifiers.Callables.noSuchVariant).single()
    }

    /** `RecordReader.readIsPresent(): Boolean` */
    val readIsPresent: IrSimpleFunctionSymbol by lazy {
      reader(Identifiers.Names.READ_IS_PRESENT.identifier)
    }

    /** `RecordReader.read<T>(type): T` */
    val read: IrSimpleFunctionSymbol by lazy { reader("read") }

    /** One of `RecordReader`'s typed readers: `readInt()`, `readDoubleOrNull()`, … */
    fun reader(name: String): IrSimpleFunctionSymbol =
      classes.recordReader.functions.single { it.owner.name.asString() == name }

    /**
     * `RecordWriter.write(value: Int)` / `write(value: Int?)` - the overload for [primitiveClass]
     * in the [isNullable] flavour.
     */
    fun writePrimitive(primitiveClass: IrClassSymbol, isNullable: Boolean): IrSimpleFunctionSymbol =
      classes.recordWriter.functions.single { function ->
        val parameters = function.owner.parameters.filter { it.kind == IrParameterKind.Regular }
        function.owner.name == Identifiers.Names.WRITE &&
          parameters.size == 1 &&
          parameters[0].type.classOrNull == primitiveClass &&
          parameters[0].type.isMarkedNullable() == isNullable
      }

    /** `RecordWriter.write(value: Any?, schema: TypeDescriptor)` */
    val writeWithDescriptor: IrSimpleFunctionSymbol by lazy {
      classes.recordWriter.functions.single { function ->
        val parameters = function.owner.parameters.filter { it.kind == IrParameterKind.Regular }
        function.owner.name == Identifiers.Names.WRITE && parameters.size == 2
      }
    }

    /**
     * `Module.define$ExpoModulesV2(builder): String?`
     */
    val define: IrSimpleFunctionSymbol by lazy {
      classes.module.functions.single { it.owner.name == Identifiers.Names.DEFINE_FUNCTION }
    }

    /**
     * `Module.name$ExpoModulesV2(): String?`, or `null` on an older runtime, whose registry defines
     * every module as it registers it.
     */
    val moduleName: IrSimpleFunctionSymbol? by lazy {
      classes.module.functions.singleOrNull { it.owner.name == Identifiers.Names.NAME_FUNCTION }
    }

    /** Rex: `Module.rex$ExpoModulesV2(): String?`, the `@Rex` member table of a `@RexModule`. */
    val rexMembers: IrSimpleFunctionSymbol? by lazy {
      classes.module.functions.singleOrNull { it.owner.name == Identifiers.Names.REX_FUNCTION }
    }

    /** `ModuleBuilder.function(jsName, vararg argTypes, returns, methodName, isAsync)` */
    val builderFunction: IrSimpleFunctionSymbol by lazy {
      classes.moduleBuilder.functions.single { it.owner.name == Identifiers.Names.FUNCTION }
    }

    /** `ModuleBuilder.property(jsName, type, mutable, propertyName, setterType)` */
    val builderProperty: IrSimpleFunctionSymbol by lazy {
      classes.moduleBuilder.functions.single { it.owner.name == Identifiers.Names.PROPERTY }
    }

    /** `ModuleBuilder.sharedClass(jsName, sharedClass, vararg argTypes)` */
    val builderSharedClass: IrSimpleFunctionSymbol by lazy {
      classes.moduleBuilder.functions.single { it.owner.name == Identifiers.Names.SHARED_CLASS }
    }

    /** Rex: `ModuleBuilder.rustOnly(jsName)`, or `null` on a runtime without it. */
    val builderRustOnly: IrSimpleFunctionSymbol? by lazy {
      classes.moduleBuilder.functions.singleOrNull { it.owner.name.asString() == "rustOnly" }
    }

    /** `ModuleBuilder.event(jsName, type)` */
    val builderEvent: IrSimpleFunctionSymbol by lazy {
      classes.moduleBuilder.functions.single { it.owner.name == Identifiers.Names.EVENT }
    }

    /** `EventSupport.bind(event, jsName, descriptor, useBuffer): Event<T>` */
    val bindEvent: IrSimpleFunctionSymbol by lazy {
      classes.eventSupport.functions.single { it.owner.name == Identifiers.Names.BIND_EVENT }
    }

    /** `Trampoline.arguments(payloadLength): TrampolineArguments` */
    val arguments: IrSimpleFunctionSymbol by lazy {
      classes.trampoline.functions.single { it.owner.name == Identifiers.Names.ARGUMENTS }
    }

    /** `Trampoline.writeResult(value, type): Int` */
    val writeResult: IrSimpleFunctionSymbol by lazy {
      classes.trampoline.functions.single { it.owner.name == Identifiers.Names.WRITE_RESULT }
    }

    /** `TrampolineArguments.finish()` */
    val finish: IrSimpleFunctionSymbol by lazy {
      classes.trampolineArguments.functions.single { it.owner.name == Identifiers.Names.FINISH }
    }

    /** `TrampolineArguments.next<T>(type): T` */
    val next: IrSimpleFunctionSymbol by lazy {
      classes.trampolineArguments.functions.single { it.owner.name == Identifiers.Names.NEXT }
    }

    /** One of `TrampolineArguments`' typed readers: `nextString()`, `nextIntOrNull()`, … */
    fun argumentsReader(name: String): IrSimpleFunctionSymbol =
      classes.trampolineArguments.functions.single { it.owner.name.asString() == name }

    /** `Bridge.fromJni(value, type): Any?` */
    val fromJni: IrSimpleFunctionSymbol by lazy {
      classes.bridge.functions.single { it.owner.name == Identifiers.Names.FROM_JNI }
    }

    /** `Bridge.toJni(value, type): Any?` */
    val toJni: IrSimpleFunctionSymbol by lazy {
      classes.bridge.functions.single { it.owner.name == Identifiers.Names.TO_JNI }
    }

    /**
     * `Module.views$ExpoModulesV2(): List<ViewType>`, or `null` on an older runtime, which has no
     * views.
     */
    val moduleViews: IrSimpleFunctionSymbol? by lazy {
      classes.module.functions.singleOrNull { it.owner.name == Identifiers.Names.VIEWS_FUNCTION }
    }

    /** `kotlin.collections.listOf(vararg elements: T)` */
    val listOf: IrSimpleFunctionSymbol by lazy {
      context.referenceFunctions(Identifiers.Callables.listOf).single { candidate ->
        val regular = candidate.owner.parameters.filter { it.kind == IrParameterKind.Regular }
        regular.size == 1 && regular[0].varargElementType != null
      }
    }

    /** `ViewPropsDecoderRegistry.register(decoder)` */
    val registerViewPropsDecoder: IrSimpleFunctionSymbol by lazy {
      classes.viewPropsDecoderRegistry.functions.single { it.owner.name == Identifiers.Names.REGISTER }
    }

    /** One of `ViewPropsInput`'s members, such as `nextTouched` or the reader `double`. */
    fun viewPropsInput(name: Name): IrSimpleFunctionSymbol =
      classes.viewPropsInput.functions.single { it.owner.name == name }

    /** `PropsMask.set(index)` */
    val propsMaskSet: IrSimpleFunctionSymbol by lazy {
      classes.propsMask.functions.single { it.owner.name == Identifiers.Names.SET }
    }

    /** `Cloneable.clone(): Any` */
    val clone: IrSimpleFunctionSymbol by lazy {
      classes.cloneable.functions.single { it.owner.name == Identifiers.Names.CLONE }
    }

    /** `PromiseHandle.launch(type, buffered, block): Job` */
    val promiseLaunch: IrSimpleFunctionSymbol by lazy {
      classes.promiseHandle.functions.single { it.owner.name == Identifiers.Names.LAUNCH }
    }

    /** `PromiseHandle.subscribeTo(promise, type, buffered)` */
    val promiseSubscribeTo: IrSimpleFunctionSymbol by lazy {
      classes.promiseHandle.functions.single { it.owner.name == Identifiers.Names.SUBSCRIBE_TO }
    }
  }
}
