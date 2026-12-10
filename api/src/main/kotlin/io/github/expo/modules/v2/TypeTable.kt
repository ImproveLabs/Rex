package io.github.expo.modules.v2

import java.util.concurrent.ConcurrentHashMap

/** The classes of one kind [ExpoTypes] has resolved, each to one [T] for the life of the process. */
internal class TypeTable<T : Any> {
  private val byClass = ConcurrentHashMap<Class<*>, T>()

  operator fun get(clazz: Class<*>): T? = byClass[clazz]

  /**
   * The entry of [clazz], made now by [create] if it has none. [create] runs under the table's lock,
   * which is reentrant: making an entry may resolve other classes of this kind, but not [clazz] itself.
   */
  fun getOrAdd(clazz: Class<*>, create: () -> T): T =
    this[clazz] ?: synchronized(this) {
      this[clazz] ?: create().also { byClass[clazz] = it }
    }
}

/**
 * A [TypeTable] whose classes are also numbered from 1, in the order they were first needed. The
 * number is the id native code keys the class by; 0 is never one.
 */
internal class NumberedTypeTable<T : Any> {
  private val classes = TypeTable<T>()

  /**
   * Entry `id` sits at `id - 1`; a slot is null while its entry is being made. Written only under
   * [classes]' lock, and published by assigning the field, so [get] reads it without one.
   */
  @Volatile
  private var byId = arrayOfNulls<Any>(INITIAL_CAPACITY)

  /** The last id given out. Guarded by [classes]' lock. */
  private var lastId = 0

  operator fun get(clazz: Class<*>): T? = classes[clazz]

  @Suppress("UNCHECKED_CAST")
  operator fun get(id: Int): T? = byId.getOrNull(id - 1) as T?

  /**
   * The entry of [clazz], made now by [create] with the next id if it has none. The id is taken
   * before [create] runs, so making the entry may resolve other classes of this kind - they take the
   * ids after it - but not [clazz] itself.
   */
  fun getOrAdd(clazz: Class<*>, create: (id: Int) -> T): T =
    classes.getOrAdd(clazz) {
      val id = ++lastId
      create(id).also { entry ->
        // Read after [create], which may have grown the array for the ids it took.
        val ids = byId.let { if (id <= it.size) it else it.copyOf(maxOf(it.size * 2, id)) }
        ids[id - 1] = entry
        byId = ids
      }
    }

  private companion object {
    const val INITIAL_CAPACITY = 16
  }
}
