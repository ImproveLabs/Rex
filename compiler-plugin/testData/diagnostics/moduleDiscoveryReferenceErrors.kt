// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoPackage
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.discoveredExpoModules
import io.github.expo.modules.v2.discoveredExpoPackages
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.records.codecFor
import io.github.expo.modules.v2.views.viewPropsDecoderFor

// The plugin replaces calls to these functions. A reference is not a call, so it would still point
// at the function, which throws.

val modules: List<ModuleDefinition<*>> by lazy { discoveredExpoModules() }

val packages: Map<String, ExpoPackage> by lazy { discoveredExpoPackages() }

val modulesReference: () -> List<ModuleDefinition<*>> = <!MODULE_DISCOVERY_REFERENCE!>::discoveredExpoModules<!>

val packagesByLazy: Map<String, ExpoPackage> by lazy(<!MODULE_DISCOVERY_REFERENCE!>::discoveredExpoPackages<!>)

val definitionReference: () -> ModuleDefinition<Real> = <!MODULE_DISCOVERY_REFERENCE!>::moduleDefinitionOf<!>

val sharedObjects: ExpoTypeIndex by lazy { discoveredExpoTypes() }

val sharedObjectsReference: () -> ExpoTypeIndex = <!MODULE_DISCOVERY_REFERENCE!>::discoveredExpoTypes<!>

fun unrelated(): Int = 1

val unrelatedReference: () -> Int = ::unrelated

// moduleDefinitionOf<T>() becomes T's generated definition, so T has to be an @ExpoModule class.
@ExpoModule
class Real : Module()

class NotAnnotated : Module()

val real: ModuleDefinition<Real> = moduleDefinitionOf<Real>()

val inferred: ModuleDefinition<Real> = moduleDefinitionOf()

val notAnnotated = <!MODULE_DEFINITION_OF_NOT_A_MODULE!>moduleDefinitionOf<NotAnnotated>()<!>

fun <T : Module> generic(): ModuleDefinition<T> = <!MODULE_DEFINITION_OF_NOT_A_MODULE!>moduleDefinitionOf<T>()<!>

// codecFor<T>() becomes T's generated codec, so T has to be a @Record class; codecFor(clazz) is an
// ordinary lookup, and a reference to it is fine.
@io.github.expo.modules.v2.Record
data class Point(val x: Int = 0) : io.github.expo.modules.v2.records.Record

class NotARecord : io.github.expo.modules.v2.records.Record

val codec = codecFor<Point>()

val notARecord = <!CODEC_FOR_NOT_A_RECORD!>codecFor<NotARecord>()<!>

val codecReference: () -> io.github.expo.modules.v2.records.RecordCodec<Point> = <!MODULE_DISCOVERY_REFERENCE!>::codecFor<!>

val byClassReference: (Class<Point>) -> io.github.expo.modules.v2.records.RecordCodec<Point> = ::codecFor

// viewPropsDecoderFor<P>() becomes P's generated decoder, so P has to be a @ViewProps class.
@io.github.expo.modules.v2.ViewProps
class CardProps {
    val title: String = ""
}

class NotViewProps

val decoder = viewPropsDecoderFor<CardProps>()

val notViewProps = <!VIEW_PROPS_DECODER_FOR_NOT_VIEW_PROPS!>viewPropsDecoderFor<NotViewProps>()<!>

val decoderReference: () -> io.github.expo.modules.v2.views.ViewPropsDecoder<CardProps> = <!MODULE_DISCOVERY_REFERENCE!>::viewPropsDecoderFor<!>

val decoderByClassReference: (Class<CardProps>) -> io.github.expo.modules.v2.views.ViewPropsDecoder<CardProps> = ::viewPropsDecoderFor
