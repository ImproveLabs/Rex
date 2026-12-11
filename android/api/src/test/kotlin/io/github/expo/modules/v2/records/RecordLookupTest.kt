package io.github.expo.modules.v2.records

// An explicit import beats a same-package declaration, so inside this package the annotation's
// simple name shadows the marker interface. [NeverRegistered] needs the marker.
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.records.Record as RecordMarker
import io.github.expo.modules.v2.converters.RecordConverter
import io.github.expo.modules.v2.registerDiscoveredTypes
import io.github.expo.modules.v2.types.TypeDescriptor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Nothing registers a record by itself: generated code names one with a bare `Other::class.java`, and
 * the registry looks the class up by name in the index `discoveredExpoTypes()` builds, the first time
 * it is needed.
 *
 * Nothing here may touch [Unvisited] by any route other than a class literal, or the test proves
 * nothing.
 */
class RecordLookupTest {
  init {
    registerDiscoveredTypes()
  }

  @Test
  fun `a class-literal lookup finds the codec in the index`() {
    val type = ExpoTypes.recordTypeOf(Unvisited::class.java)
    assertNotNull(type, "Unvisited was not found in the index")
    assertEquals("Unvisited", type.schema.name)
  }

  @Test
  fun `a descriptor naming a record no code has touched resolves its converter`() {
    val converter = TypeDescriptor.Simple(AlsoUnvisited::class.java, false).converter
    assertTrue(converter is RecordConverter, converter.toString())
  }

  @Test
  fun `a Record with no codec is answered with null, repeatably`() {
    // No index has a codec for it, and the miss must stay a miss: no cached verdict to get stale, and
    // nothing that turns the second answer into a different one.
    assertNull(ExpoTypes.recordTypeOf(NeverRegistered::class.java))
    assertNull(ExpoTypes.recordTypeOf(NeverRegistered::class.java))
  }

  @Test
  fun `a class that is not a Record is answered without a name lookup`() {
    assertNull(ExpoTypes.recordTypeOf(String::class.java))
  }
}

@Record
private data class Unvisited(val x: Int) : io.github.expo.modules.v2.records.Record

@Record
private data class AlsoUnvisited(val y: Int) : io.github.expo.modules.v2.records.Record

/** A record with no codec at all: the registry must answer null, every time. */
private class NeverRegistered : RecordMarker
