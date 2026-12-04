// Stand-ins for the ExpoModulesJSI and expo-modules-core symbols that the macro expansions in this
// directory use, with the signatures of the real ones. `AnyViewProps` and the macro declarations
// are copies of `ios/Core/Views/v2/AnyViewProps.swift` and `ios/Core/ExpoModulesMacros.swift` in
// expo-modules-core. The view protocols keep the requirements and defaults of
// `ios/Core/Views/v2/AnyNativeView.swift` and `AnyNativeSwiftUIView.swift` that the expansions and
// the views of `Views.swift` use. `AnyJavaScriptClass` has the hooks that core requires,
// `SharedObject` keeps the hooks of `ios/Core/SharedObjects/SharedObject.swift`, `Record` keeps
// `ios/Core/Records/Record.swift`, and `AnyModule` / `EventEmitter` / `EventDispatcher` keep the module and event
// hooks. `_Mutex` is a typealias, as in `ios/Core/ExpoModulesMacros.swift`, of the `Mutex` of the
// Synchronization framework in place of core's backport. `check-compile.js` builds this file as the `Core` module,
// with library evolution.

import Combine
import SwiftUI
import Synchronization

// MARK: - ExpoModulesJSI

@globalActor
public actor JavaScriptActor: GlobalActor {
  public static let shared = JavaScriptActor()

  private init() {}
}

/// Backing storage for stand-in JavaScript values so `main.swift` can exercise `@ViewProps`,
/// `@Record`, `@Union`, and `@ExpoModule` expansions at run time.
public enum JSStorage: @unchecked Sendable {
  case undefined
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSStorage])
  case object(JSObjectStorage)
}

/// Mutable backing store for a stand-in `JavaScriptObject`.
public final class JSObjectStorage: @unchecked Sendable {
  public var properties: [String: JSStorage]
  public var boundFunctions: [String] = []
  public var boundSymbols: [String] = []
  public var definedProperties: [String] = []
  public var lazyProperties: [String] = []

  public init(_ properties: [String: JSStorage] = [:]) {
    self.properties = properties
  }
}

public final class JavaScriptRuntime: @unchecked Sendable {
  private var cacheStorage: [ObjectIdentifier: AnyObject] = [:]
  /// The labels of the scripts that `eval` evaluated, so `main.swift` can check the members written in JavaScript.
  public private(set) var evaluatedLabels: [String] = []

  public init() {}

  public enum Cache {
    public final class Key<Value: AnyObject>: @unchecked Sendable {
      public init() {}
    }
  }

  @JavaScriptActor
  public func cached<Value: AnyObject>(_ key: Cache.Key<Value>, make: () -> Value) -> Value {
    let id = ObjectIdentifier(key)
    if let existing = cacheStorage[id] as? Value {
      return existing
    }
    let value = make()
    cacheStorage[id] = value
    return value
  }

  @JavaScriptActor
  public func createObject() -> JavaScriptObject {
    return JavaScriptObject(storage: JSObjectStorage())
  }

  /// Evaluates nothing: it records the label and returns the source as a string, which stands in for the function
  /// that the script evaluates to.
  @discardableResult
  @JavaScriptActor
  public func eval(label: String? = nil, _ source: String) throws -> JavaScriptValue {
    evaluatedLabels.append(label ?? "<<evaluated>>")
    return JavaScriptValue(storage: .string(source))
  }

  public func execute<Result>(
    _ body: sending @JavaScriptActor () throws -> sending Result
  ) async throws -> sending Result {
    return try await runOnJSActor(body)
  }

  @JavaScriptActor
  private func runOnJSActor<Result>(
    _ body: sending @JavaScriptActor () throws -> sending Result
  ) throws -> sending Result {
    return try body()
  }
}

public struct JavaScriptPropNameID: ~Copyable {
  let name: String

  public init(_ runtime: borrowing JavaScriptRuntime, string: String) {
    self.name = string
  }

  public init(_ runtime: borrowing JavaScriptRuntime, symbol: borrowing JavaScriptSymbol) {
    self.name = symbol.description
  }
}

public struct JavaScriptSymbol: ~Copyable {
  public enum WellKnown: String, Sendable {
    case asyncIterator
    case hasInstance
    case isConcatSpreadable
    case iterator
    case match
    case matchAll
    case replace
    case search
    case species
    case split
    case toPrimitive
    case toStringTag
    case unscopables
  }

  public enum Shared: Sendable {
    case wellKnown(WellKnown)
    case `for`(String)

    var description: String {
      switch self {
      case .wellKnown(let symbol):
        return "Symbol.\(symbol.rawValue)"
      case .for(let key):
        return "Symbol.for(\(key))"
      }
    }
  }

  let description: String

  @JavaScriptActor
  public static func wellKnown(
    _ runtime: borrowing JavaScriptRuntime,
    _ symbol: WellKnown
  ) throws -> JavaScriptSymbol {
    return JavaScriptSymbol(description: "Symbol.\(symbol.rawValue)")
  }

  @JavaScriptActor
  public static func `for`(
    _ runtime: borrowing JavaScriptRuntime,
    _ key: String
  ) throws -> JavaScriptSymbol {
    return JavaScriptSymbol(description: "Symbol.for(\(key))")
  }
}

/// Bitmask of JavaScript value kinds, used by `@Union` to skip incompatible candidates.
public struct JavaScriptValueKinds: OptionSet, Sendable {
  public let rawValue: UInt32

  public init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public static let undefined = JavaScriptValueKinds(rawValue: 1 << 0)
  public static let null = JavaScriptValueKinds(rawValue: 1 << 1)
  public static let bool = JavaScriptValueKinds(rawValue: 1 << 2)
  public static let number = JavaScriptValueKinds(rawValue: 1 << 3)
  public static let string = JavaScriptValueKinds(rawValue: 1 << 4)
  public static let object = JavaScriptValueKinds(rawValue: 1 << 5)
  public static let symbol = JavaScriptValueKinds(rawValue: 1 << 6)
  public static let function = JavaScriptValueKinds(rawValue: 1 << 7)
  public static let bigint = JavaScriptValueKinds(rawValue: 1 << 8)
  public static let all: JavaScriptValueKinds = [
    .undefined, .null, .bool, .number, .string, .object, .symbol, .function, .bigint,
  ]

  public init(of value: borrowing JavaScriptBorrowedValue) {
    switch value.storage {
    case .undefined:
      self = .undefined
    case .null:
      self = .null
    case .bool:
      self = .bool
    case .number:
      self = .number
    case .string:
      self = .string
    case .array, .object:
      self = .object
    }
  }
}

/// A borrowed JavaScript value backed by `JSStorage`.
public struct JavaScriptBorrowedValue: ~Copyable {
  public let storage: JSStorage

  public init(storage: JSStorage) {
    self.storage = storage
  }

  public init(number: Double?) {
    self.storage = number.map(JSStorage.number) ?? .null
  }

  var number: Double? {
    if case .number(let value) = storage {
      return value
    }
    return nil
  }

  public func isNull() -> Bool {
    if case .null = storage {
      return true
    }
    return false
  }

  public func isUndefined() -> Bool {
    if case .undefined = storage {
      return true
    }
    return false
  }

  public var kind: JavaScriptValue.Kind {
    return JavaScriptValue(storage: storage).kind
  }

  public func copied(in runtime: JavaScriptRuntime) -> JavaScriptValue {
    return JavaScriptValue(storage: storage)
  }

  public func asObject(in runtime: JavaScriptRuntime) throws -> JavaScriptObject {
    guard case .object(let objectStorage) = storage else {
      throw DecodingError()
    }
    return JavaScriptObject(storage: objectStorage)
  }
}

/// The arguments of a JavaScript call, which the `@JS` members read.
public struct JavaScriptValuesBuffer: ~Copyable {
  let values: [JSStorage]

  public init(_ values: [JSStorage] = []) {
    self.values = values
  }

  public var count: Int {
    return values.count
  }

  public func borrowedValue(at index: Int) -> JavaScriptBorrowedValue {
    return JavaScriptBorrowedValue(storage: values[index])
  }
}

extension JavaScriptRuntime {
  public typealias HostFunctionClosure =
    @JavaScriptActor (
      _ this: borrowing JavaScriptBorrowedValue,
      _ arguments: consuming JavaScriptValuesBuffer,
      _ result: borrowing JavaScriptValue.Slot,
      _ runtime: borrowing JavaScriptRuntime
    ) throws -> Void

  public typealias AsyncFunctionBody =
    @JavaScriptActor (_ runtime: JavaScriptRuntime) async throws -> JavaScriptValue

  public typealias AsyncHostFunctionClosure =
    @JavaScriptActor (
      _ this: borrowing JavaScriptBorrowedValue,
      _ arguments: consuming JavaScriptValuesBuffer,
      _ runtime: borrowing JavaScriptRuntime
    ) throws -> AsyncFunctionBody
}

/// An owning JavaScript value backed by `JSStorage`.
public final class JavaScriptValue: @unchecked Sendable {
  public enum Kind: String, Sendable {
    case undefined
    case null
    case bool
    case number
    case string
    case object
  }

  public let storage: JSStorage

  public init(storage: JSStorage) {
    self.storage = storage
  }

  public init(number: Double?) {
    self.storage = number.map(JSStorage.number) ?? .null
  }

  public static func undefined() -> JavaScriptValue {
    return JavaScriptValue(storage: .undefined)
  }

  public static func null() -> JavaScriptValue {
    return JavaScriptValue(storage: .null)
  }

  public var kind: Kind {
    switch storage {
    case .undefined:
      return .undefined
    case .null:
      return .null
    case .bool:
      return .bool
    case .number:
      return .number
    case .string:
      return .string
    case .array, .object:
      return .object
    }
  }

  public func withBorrowedValue<R>(
    in runtime: borrowing JavaScriptRuntime,
    _ body: (borrowing JavaScriptBorrowedValue) throws -> R
  ) rethrows -> R {
    let borrowed = JavaScriptBorrowedValue(storage: storage)
    return try body(borrowed)
  }

  public func asObject() throws -> JavaScriptObject {
    guard case .object(let objectStorage) = storage else {
      throw DecodingError()
    }
    return JavaScriptObject(storage: objectStorage)
  }

  /// Where a host function or encoder writes its result.
  public struct Slot: ~Copyable {
    final class Box {
      var storage: JSStorage = .undefined
    }

    let box = Box()

    public init() {}

    public func emplace(_ value: JavaScriptValue) {
      box.storage = value.storage
    }

    public func emplace(_ object: consuming JavaScriptObject) {
      box.storage = .object(object.storage)
    }

    func emplaceStorage(_ storage: JSStorage) {
      box.storage = storage
    }

    public func takeStorage() -> JSStorage {
      return box.storage
    }
  }
}

// MARK: - Free-form Any conversions

// The free-form conversions of `JavaScriptCodable+Any.swift` in ExpoModulesJSI, for types that hold `Any`.
// Numbers preserve the legacy `Props.swift` shapes (`[n]`, `["value": n]`, `[["value": n]]`) while
// objects, arrays, strings and booleans decode and encode structurally for `@Record` round-trips.
extension JavaScriptValue {
  @JavaScriptActor
  public static func decodeAny(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Any {
    return try storageToAny(value.storage)
  }

  @JavaScriptActor
  public static func decodeAnyArray(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> [Any] {
    if case .array(let items) = value.storage {
      return try items.map(storageToAny)
    }
    return [try freeFormNumber(value.number)]
  }

  @JavaScriptActor
  public static func decodeAnyDictionary(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> [String: Any] {
    if case .object(let objectStorage) = value.storage {
      var result: [String: Any] = [:]
      for (key, item) in objectStorage.properties {
        result[key] = try storageToAny(item)
      }
      return result
    }
    return ["value": try freeFormNumber(value.number)]
  }

  @JavaScriptActor
  public static func decodeAny<T>(
    _ value: borrowing JavaScriptValue,
    as type: T.Type,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> T {
    if case .number(let number) = value.storage {
      let decoded: [[String: Any]] = [["value": number]]
      guard let result = decoded as Any as? T else {
        throw DecodingError()
      }
      return result
    }
    let decoded = try storageToAny(value.storage)
    guard let result = decoded as? T else {
      throw DecodingError()
    }
    return result
  }

  @JavaScriptActor
  public static func encodeAny(
    _ value: Any,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    return JavaScriptValue(storage: try anyToStorage(value))
  }

  @JavaScriptActor
  public static func encodeAnyArray(
    _ value: [Any],
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    return JavaScriptValue(storage: .array(try value.map(anyToStorage)))
  }

  @JavaScriptActor
  public static func encodeAnyDictionary(
    _ value: [String: Any],
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    var dict: [String: JSStorage] = [:]
    for (key, item) in value {
      dict[key] = try anyToStorage(item)
    }
    return JavaScriptValue(storage: .object(JSObjectStorage(dict)))
  }

  private static func freeFormNumber(_ number: Double?) throws -> Double {
    guard let number else {
      throw DecodingError()
    }
    return number
  }

  private static func storageToAny(_ storage: JSStorage) throws -> Any {
    switch storage {
    case .undefined, .null:
      throw DecodingError()
    case .bool(let value):
      return value
    case .number(let value):
      return value
    case .string(let value):
      return value
    case .array(let items):
      return try items.map(storageToAny)
    case .object(let objectStorage):
      var dict: [String: Any] = [:]
      for (key, item) in objectStorage.properties {
        dict[key] = try storageToAny(item)
      }
      return dict
    }
  }

  private static func anyToStorage(_ value: Any) throws -> JSStorage {
    if let optional = value as? OptionalProtocol, optional.isNilValue {
      return .null
    }
    if let bool = value as? Bool {
      return .bool(bool)
    }
    if let int = value as? Int {
      return .number(Double(int))
    }
    if let double = value as? Double {
      return .number(double)
    }
    if let string = value as? String {
      return .string(string)
    }
    if let array = value as? [Any] {
      return .array(try array.map(anyToStorage))
    }
    if let dict = value as? [String: Any] {
      var mapped: [String: JSStorage] = [:]
      for (key, item) in dict {
        mapped[key] = try anyToStorage(item)
      }
      return .object(JSObjectStorage(mapped))
    }
    throw DecodingError()
  }
}

private protocol OptionalProtocol {
  var isNilValue: Bool { get }
}

extension Optional: OptionalProtocol {
  var isNilValue: Bool {
    return self == nil
  }
}

// MARK: - Tuple and container conversions

extension JavaScriptValue {
  @JavaScriptActor
  public static func encoding(
    in runtime: borrowing JavaScriptRuntime,
    _ body: (borrowing JavaScriptValue.Slot) throws -> Void
  ) throws -> JavaScriptValue {
    let slot = JavaScriptValue.Slot()
    try body(slot)
    return JavaScriptValue(storage: slot.takeStorage())
  }

  @JavaScriptActor
  public static func decodeTuple<each Element: JavaScriptDecodable>(
    _ value: borrowing JavaScriptBorrowedValue,
    as types: repeat (each Element).Type,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> (repeat each Element) {
    guard case .array(let items) = value.storage else {
      throw DecodingError()
    }
    var index = 0
    func next<T: JavaScriptDecodable>(_ type: T.Type) throws -> T {
      guard index < items.count else {
        throw DecodingError()
      }
      let item = items[index]
      index += 1
      return try T.decode(JavaScriptBorrowedValue(storage: item), in: runtime)
    }
    return (repeat try next(each types))
  }

  @JavaScriptActor
  public static func decodeTuple<each Element: JavaScriptDecodable>(
    _ value: borrowing JavaScriptBorrowedValue,
    labels: [String],
    as types: repeat (each Element).Type,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> (repeat each Element) {
    guard case .object(let objectStorage) = value.storage else {
      throw DecodingError()
    }
    var index = 0
    func next<T: JavaScriptDecodable>(_ type: T.Type) throws -> T {
      guard index < labels.count else {
        throw DecodingError()
      }
      let label = labels[index]
      index += 1
      let item = objectStorage.properties[label] ?? .undefined
      return try T.decode(JavaScriptBorrowedValue(storage: item), in: runtime)
    }
    return (repeat try next(each types))
  }

  @JavaScriptActor
  public static func decodeTuple<each Element>(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime,
    _ decoders: repeat
      (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws ->
      each Element
  ) throws -> (repeat each Element) {
    guard case .array(let items) = value.storage else {
      throw DecodingError()
    }
    var index = 0
    func next<T>(
      _ decoder: (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> T
    ) throws -> T {
      guard index < items.count else {
        throw DecodingError()
      }
      let item = items[index]
      index += 1
      return try decoder(JavaScriptBorrowedValue(storage: item), runtime)
    }
    return (repeat try next(each decoders))
  }

  @JavaScriptActor
  public static func decodeTuple<each Element>(
    _ value: borrowing JavaScriptBorrowedValue,
    labels: [String],
    in runtime: borrowing JavaScriptRuntime,
    _ decoders: repeat
      (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws ->
      each Element
  ) throws -> (repeat each Element) {
    guard case .object(let objectStorage) = value.storage else {
      throw DecodingError()
    }
    var index = 0
    func next<T>(
      _ decoder: (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> T
    ) throws -> T {
      guard index < labels.count else {
        throw DecodingError()
      }
      let label = labels[index]
      index += 1
      let item = objectStorage.properties[label] ?? .undefined
      return try decoder(JavaScriptBorrowedValue(storage: item), runtime)
    }
    return (repeat try next(each decoders))
  }

  @JavaScriptActor
  public static func encodeTuple<each Element: JavaScriptEncodable>(
    _ value: (repeat each Element),
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    var items: [JSStorage] = []
    func append<T: JavaScriptEncodable>(_ element: T) throws {
      let elementSlot = JavaScriptValue.Slot()
      try T.encode(element, into: elementSlot, in: runtime)
      items.append(elementSlot.takeStorage())
    }
    repeat try append(each value)
    slot.emplaceStorage(.array(items))
  }

  @JavaScriptActor
  public static func encodeTuple<each Element: JavaScriptEncodable>(
    _ value: (repeat each Element),
    labels: [String],
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    var dict: [String: JSStorage] = [:]
    var index = 0
    func append<T: JavaScriptEncodable>(_ element: T) throws {
      let elementSlot = JavaScriptValue.Slot()
      try T.encode(element, into: elementSlot, in: runtime)
      dict[labels[index]] = elementSlot.takeStorage()
      index += 1
    }
    repeat try append(each value)
    slot.emplaceStorage(.object(JSObjectStorage(dict)))
  }

  @JavaScriptActor
  public static func encodeTuple<each Element>(
    _ value: (repeat each Element),
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime,
    _ encoders: repeat
      (each Element, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime)
      throws -> Void
  ) throws {
    var items: [JSStorage] = []
    func append<T>(
      _ element: T,
      _ encoder: (T, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
    ) throws {
      let elementSlot = JavaScriptValue.Slot()
      try encoder(element, elementSlot, runtime)
      items.append(elementSlot.takeStorage())
    }
    repeat try append(each value, each encoders)
    slot.emplaceStorage(.array(items))
  }

  @JavaScriptActor
  public static func encodeTuple<each Element>(
    _ value: (repeat each Element),
    labels: [String],
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime,
    _ encoders: repeat
      (each Element, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime)
      throws -> Void
  ) throws {
    var dict: [String: JSStorage] = [:]
    var index = 0
    func append<T>(
      _ element: T,
      _ encoder: (T, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
    ) throws {
      let elementSlot = JavaScriptValue.Slot()
      try encoder(element, elementSlot, runtime)
      dict[labels[index]] = elementSlot.takeStorage()
      index += 1
    }
    repeat try append(each value, each encoders)
    slot.emplaceStorage(.object(JSObjectStorage(dict)))
  }

  @JavaScriptActor
  public static func decodeOptional<T>(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime,
    wrapped: (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> T
  ) throws -> T? {
    if value.isNull() || value.isUndefined() {
      return nil
    }
    return try wrapped(value, runtime)
  }

  @JavaScriptActor
  public static func decodeArray<T>(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime,
    element: (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> T
  ) throws -> [T] {
    guard case .array(let items) = value.storage else {
      return [try element(value, runtime)]
    }
    return try items.map { try element(JavaScriptBorrowedValue(storage: $0), runtime) }
  }

  @JavaScriptActor
  public static func decodeDictionary<T>(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime,
    value decodeValue: (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> T
  ) throws -> [String: T] {
    guard case .object(let objectStorage) = value.storage else {
      throw DecodingError()
    }
    var result: [String: T] = [:]
    for (key, item) in objectStorage.properties {
      result[key] = try decodeValue(JavaScriptBorrowedValue(storage: item), runtime)
    }
    return result
  }

  @JavaScriptActor
  public static func encodeOptional<T>(
    _ value: T?,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime,
    wrapped: (T, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) throws {
    guard let value else {
      slot.emplaceStorage(.null)
      return
    }
    try wrapped(value, slot, runtime)
  }

  @JavaScriptActor
  public static func encodeArray<T>(
    _ value: [T],
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime,
    element: (T, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) throws {
    var items: [JSStorage] = []
    for item in value {
      let itemSlot = JavaScriptValue.Slot()
      try element(item, itemSlot, runtime)
      items.append(itemSlot.takeStorage())
    }
    slot.emplaceStorage(.array(items))
  }

  @JavaScriptActor
  public static func encodeDictionary<T>(
    _ value: [String: T],
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime,
    value encodeValue: (T, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) throws {
    var dict: [String: JSStorage] = [:]
    for (key, item) in value {
      let itemSlot = JavaScriptValue.Slot()
      try encodeValue(item, itemSlot, runtime)
      dict[key] = itemSlot.takeStorage()
    }
    slot.emplaceStorage(.object(JSObjectStorage(dict)))
  }
}

// MARK: - JavaScriptCallback

/// Stand-in for the callback wrapper used by `@JS` closure arguments.
public final class JavaScriptCallback: @unchecked Sendable {
  public struct Arguments: ~Copyable {
    public init() {}

    @JavaScriptActor
    public func emplace<T: JavaScriptEncodable>(
      _ value: T,
      at index: Int,
      in runtime: borrowing JavaScriptRuntime
    ) throws {}

    @JavaScriptActor
    public func emplace(
      at index: Int,
      _ encode: @JavaScriptActor (borrowing JavaScriptValue.Slot) throws -> Void
    ) throws {
      let slot = JavaScriptValue.Slot()
      try encode(slot)
    }
  }

  public init() {}

  @JavaScriptActor
  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptCallback {
    return JavaScriptCallback()
  }

  @JavaScriptActor
  public static func decodeIfPresent(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptCallback? {
    if value.isNull() || value.isUndefined() {
      return nil
    }
    return JavaScriptCallback()
  }

  public func invokeDetached() {}

  public func invokeDetached<Values>(
    _ values: Values,
    argumentCount: Int,
    _ emplace: @JavaScriptActor (Values, borrowing Arguments, borrowing JavaScriptRuntime) throws -> Void
  ) {}

  public func invokeBlocking() throws {}

  public func invokeBlocking<Result: JavaScriptDecodable>(returning type: Result.Type) throws -> Result {
    throw DecodingError()
  }

  public func invokeBlocking<Values>(
    _ values: Values,
    argumentCount: Int,
    _ emplace: @JavaScriptActor (Values, borrowing Arguments, borrowing JavaScriptRuntime) throws -> Void
  ) throws {}

  public func invokeBlocking<Values, Result: JavaScriptDecodable>(
    _ values: Values,
    argumentCount: Int,
    returning type: Result.Type,
    _ emplace: @JavaScriptActor (Values, borrowing Arguments, borrowing JavaScriptRuntime) throws -> Void
  ) throws -> Result {
    throw DecodingError()
  }

  public func invokeBlocking<Values, Result>(
    _ values: Values,
    argumentCount: Int,
    decoding: @JavaScriptActor (borrowing JavaScriptBorrowedValue, borrowing JavaScriptRuntime) throws -> Result,
    _ emplace: @JavaScriptActor (Values, borrowing Arguments, borrowing JavaScriptRuntime) throws -> Void
  ) throws -> Result {
    throw DecodingError()
  }

  public func invokeAsync<each Arg: JavaScriptEncodable & Sendable>(_ args: repeat each Arg) async throws {}

  public func invokeAsync<each Arg: JavaScriptEncodable & Sendable, Result: JavaScriptDecodable & Sendable>(
    _ args: repeat each Arg,
    returning type: Result.Type
  ) async throws -> Result {
    throw DecodingError()
  }

  public func reportError(_ error: any Error) {}
}

// MARK: - Protocols and primitive conformances

public struct DecodingError: Error {}

public protocol AnyArgument {}

public protocol JavaScriptEncodable: ~Copyable {
  @JavaScriptActor
  static func encode(_ value: borrowing Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue

  @JavaScriptActor
  static func encode(
    _ value: borrowing Self,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws
}

extension JavaScriptEncodable {
  @JavaScriptActor
  public static func encode(_ value: borrowing Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue
  {
    let slot = JavaScriptValue.Slot()
    try Self.encode(value, into: slot, in: runtime)
    return JavaScriptValue(storage: slot.takeStorage())
  }

  @JavaScriptActor
  public static func encode(
    _ value: borrowing Self,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplace(try Self.encode(value, in: runtime))
  }

  @JavaScriptActor
  public func toJavaScriptValue(in runtime: borrowing JavaScriptRuntime) -> JavaScriptValue {
    return (try? Self.encode(self, in: runtime)) ?? .undefined()
  }
}

public protocol JavaScriptDecodable: ~Copyable {
  static var decodableKinds: JavaScriptValueKinds { get }

  @JavaScriptActor
  static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self
}

extension JavaScriptDecodable where Self: ~Copyable {
  public static var decodableKinds: JavaScriptValueKinds {
    return .all
  }
}

extension Bool: AnyArgument, JavaScriptEncodable, JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .bool }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Bool {
    guard case .bool(let flag) = value.storage else {
      throw DecodingError()
    }
    return flag
  }

  public static func encode(
    _ value: Bool,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplaceStorage(.bool(value))
  }
}

extension Int: AnyArgument, JavaScriptEncodable, JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .number }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Int {
    guard let number = value.number else {
      throw DecodingError()
    }
    return Int(number)
  }

  public static func encode(
    _ value: Int,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplaceStorage(.number(Double(value)))
  }
}

extension Double: AnyArgument, JavaScriptEncodable, JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .number }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Double {
    guard let number = value.number else {
      throw DecodingError()
    }
    return number
  }

  public static func encode(
    _ value: Double,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplaceStorage(.number(value))
  }
}

extension String: AnyArgument, JavaScriptEncodable, JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .string }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> String {
    switch value.storage {
    case .string(let text):
      return text
    case .number(let number):
      return String(number)
    default:
      throw DecodingError()
    }
  }

  public static func encode(
    _ value: String,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplaceStorage(.string(value))
  }
}

extension Array: AnyArgument where Element: AnyArgument {}

extension Array: JavaScriptEncodable where Element: JavaScriptEncodable {
  public static func encode(
    _ value: Array,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    var items: [JSStorage] = []
    for element in value {
      let elementSlot = JavaScriptValue.Slot()
      try Element.encode(element, into: elementSlot, in: runtime)
      items.append(elementSlot.takeStorage())
    }
    slot.emplaceStorage(.array(items))
  }
}

extension Array: JavaScriptDecodable where Element: JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds {
    return Element.decodableKinds.union(.object)
  }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Array {
    if case .array(let items) = value.storage {
      return try items.map { try Element.decode(JavaScriptBorrowedValue(storage: $0), in: runtime) }
    }
    return [try Element.decode(value, in: runtime)]
  }
}

extension Dictionary: AnyArgument where Key == String, Value: AnyArgument {}

extension Dictionary: JavaScriptEncodable where Key == String, Value: JavaScriptEncodable {
  public static func encode(
    _ value: Dictionary,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    var dict: [String: JSStorage] = [:]
    for (key, item) in value {
      let itemSlot = JavaScriptValue.Slot()
      try Value.encode(item, into: itemSlot, in: runtime)
      dict[key] = itemSlot.takeStorage()
    }
    slot.emplaceStorage(.object(JSObjectStorage(dict)))
  }
}

extension Dictionary: JavaScriptDecodable where Key == String, Value: JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .object }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Dictionary {
    guard case .object(let objectStorage) = value.storage else {
      throw DecodingError()
    }
    var result: [String: Value] = [:]
    for (key, item) in objectStorage.properties {
      result[key] = try Value.decode(JavaScriptBorrowedValue(storage: item), in: runtime)
    }
    return result
  }
}

extension Optional: AnyArgument where Wrapped: AnyArgument {}

extension Optional: JavaScriptEncodable where Wrapped: JavaScriptEncodable {
  public static func encode(
    _ value: Optional,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    guard let value else {
      slot.emplaceStorage(.null)
      return
    }
    try Wrapped.encode(value, into: slot, in: runtime)
  }
}

extension Optional: JavaScriptDecodable where Wrapped: JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds {
    return Wrapped.decodableKinds.union([.null, .undefined])
  }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Optional {
    return value.isNull() || value.isUndefined() ? nil : try Wrapped.decode(value, in: runtime)
  }
}

extension Set: JavaScriptEncodable where Element: JavaScriptEncodable {
  public static func encode(
    _ value: Set,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    var items: [JSStorage] = []
    for element in value {
      let elementSlot = JavaScriptValue.Slot()
      try Element.encode(element, into: elementSlot, in: runtime)
      items.append(elementSlot.takeStorage())
    }
    slot.emplaceStorage(.array(items))
  }
}

extension Set: JavaScriptDecodable where Element: JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds {
    return Element.decodableKinds.union(.object)
  }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> Set {
    let elements = try [Element].decode(value, in: runtime)
    return Set(elements)
  }
}

extension JavaScriptValue: AnyArgument, JavaScriptEncodable, JavaScriptDecodable {
  public static var decodableKinds: JavaScriptValueKinds { .all }

  public static func decode(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    return value.copied(in: runtime)
  }

  public static func encode(
    _ value: JavaScriptValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    return value
  }

  public static func encode(
    _ value: JavaScriptValue,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    slot.emplace(value)
  }
}

// MARK: - JavaScriptObject

/// Stand-in for `JavaScriptObject` supporting both `@Record` property reads/writes and `@JS` member
/// bindings.
public struct JavaScriptObject: Sendable, ~Copyable {
  public let storage: JSObjectStorage

  public struct PropertyDescriptor {
    public init(configurable: Bool = false, enumerable: Bool = false, writable: Bool = false) {}
  }

  public struct PropertyOptions: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
      self.rawValue = rawValue
    }

    public static let enumerable = PropertyOptions(rawValue: 1 << 0)
    public static let configurable = PropertyOptions(rawValue: 1 << 1)
    public static let writable = PropertyOptions(rawValue: 1 << 2)
  }

  public init(storage: JSObjectStorage = JSObjectStorage()) {
    self.storage = storage
  }

  public func asValue() -> JavaScriptValue {
    return JavaScriptValue(storage: .object(storage))
  }

  public consuming func takeValue() -> JavaScriptValue {
    return JavaScriptValue(storage: .object(storage))
  }

  @JavaScriptActor
  public func withBorrowedProperty<R>(
    _ name: String,
    _ body: (borrowing JavaScriptBorrowedValue) throws -> R
  ) throws -> R {
    let value = JavaScriptBorrowedValue(storage: storage.properties[name] ?? .undefined)
    return try body(value)
  }

  @JavaScriptActor
  public func withBorrowedProperty<R>(
    _ propName: borrowing JavaScriptPropNameID,
    _ body: (borrowing JavaScriptBorrowedValue) throws -> R
  ) throws -> R {
    let value = JavaScriptBorrowedValue(storage: storage.properties[propName.name] ?? .undefined)
    return try body(value)
  }

  public func setProperty(_ name: String, value: Bool) {
    storage.properties[name] = .bool(value)
  }

  public func setProperty(_ name: String, value: JavaScriptValue) {
    storage.properties[name] = value.storage
  }

  public func setProperty(_ propName: borrowing JavaScriptPropNameID, value: JavaScriptValue) {
    storage.properties[propName.name] = value.storage
  }

  @JavaScriptActor
  public func setProperty<T: JavaScriptEncodable>(_ name: String, encoding value: T) throws {
    let slot = JavaScriptValue.Slot()
    try T.encode(value, into: slot, in: JavaScriptRuntime())
    storage.properties[name] = slot.takeStorage()
  }

  @JavaScriptActor
  public func setProperty<T: JavaScriptEncodable>(
    _ propName: borrowing JavaScriptPropNameID,
    encoding value: T
  ) throws {
    let slot = JavaScriptValue.Slot()
    try T.encode(value, into: slot, in: JavaScriptRuntime())
    storage.properties[propName.name] = slot.takeStorage()
  }

  @JavaScriptActor
  public func setProperty(
    _ name: String,
    _ encode: (borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) throws {
    let slot = JavaScriptValue.Slot()
    try encode(slot, JavaScriptRuntime())
    storage.properties[name] = slot.takeStorage()
  }

  @JavaScriptActor
  public func setProperty(
    _ propName: borrowing JavaScriptPropNameID,
    _ encode: (borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) throws {
    let slot = JavaScriptValue.Slot()
    try encode(slot, JavaScriptRuntime())
    storage.properties[propName.name] = slot.takeStorage()
  }

  public func setProperty(_ name: String, function: sending @escaping JavaScriptRuntime.HostFunctionClosure) {
    storage.boundFunctions.append(name)
  }

  public func setProperty(_ name: String, function: sending @escaping JavaScriptRuntime.AsyncHostFunctionClosure) {
    storage.boundFunctions.append(name)
  }

  public func setProperty(
    _ symbol: borrowing JavaScriptSymbol,
    function: sending @escaping JavaScriptRuntime.HostFunctionClosure
  ) {
    storage.boundSymbols.append(symbol.description)
  }

  public func setProperty(
    _ symbol: borrowing JavaScriptSymbol,
    function: sending @escaping JavaScriptRuntime.AsyncHostFunctionClosure
  ) {
    storage.boundSymbols.append(symbol.description)
  }

  public func defineProperty(_ name: String, descriptor: borrowing JavaScriptObject) {
    storage.definedProperties.append(name)
  }

  public func defineProperty(_ symbol: borrowing JavaScriptSymbol, descriptor: borrowing JavaScriptObject) {
    storage.boundSymbols.append(symbol.description)
  }

  public func defineProperty(_ name: String, descriptor: PropertyDescriptor) {}

  public func defineProperty(_ symbol: borrowing JavaScriptSymbol, descriptor: PropertyDescriptor) {}

  public func defineLazyProperty<T: JavaScriptEncodable>(
    _ name: String,
    options: PropertyOptions,
    factory:
      sending @escaping @JavaScriptActor (
        _ this: borrowing JavaScriptBorrowedValue,
        _ runtime: borrowing JavaScriptRuntime
      ) throws -> T
  ) {
    storage.lazyProperties.append(name)
  }

  public func defineLazyProperty<T: JavaScriptEncodable>(
    symbol: JavaScriptSymbol.Shared,
    options: PropertyOptions,
    factory:
      sending @escaping @JavaScriptActor (
        _ this: borrowing JavaScriptBorrowedValue,
        _ runtime: borrowing JavaScriptRuntime
      ) throws -> T
  ) throws {
    storage.boundSymbols.append(symbol.description)
  }
}

// MARK: - Exceptions

public enum Exceptions {
  public struct ArgumentsRangeMismatch: Error, Sendable {
    public init(_ param: (functionName: String, received: Int, required: Int, maximum: Int)) {}
  }

  public struct UnionCaseMismatch: Error, Sendable {
    public let unionName: String
    public let received: String
    public let expected: [String]

    public init(_ param: (unionName: String, received: String, expected: [String])) {
      self.unionName = param.unionName
      self.received = param.received
      self.expected = param.expected
    }
  }
}

public struct RecordPropertyRequiredException: Error, Sendable {
  public let key: String

  public init(_ key: String) {
    self.key = key
  }
}

public struct RecordDictionaryConversionException: Error, Sendable {
  public let typeName: String

  public init(_ typeName: String) {
    self.typeName = typeName
  }
}

// MARK: - Records and Unions

public protocol Record: JavaScriptDecodable, JavaScriptEncodable, AnyArgument {
  init()

  @JavaScriptActor
  static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self

  static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self

  func toDictionary(appContext: AppContext?) -> [String: Any]

  @JavaScriptActor
  func toObject(appContext: AppContext) throws -> JavaScriptObject
}

extension Record {
  public static var decodableKinds: JavaScriptValueKinds { .object }
}

@attached(
  member,
  names: named(_assertTypesConformance),
  named(init),
  named(from),
  named(toDictionary),
  named(toObject),
  named(_PropNames),
  named(decode),
  named(encode)
)
@attached(extension, conformances: Record)
public macro Record() =
  #externalMacro(module: "ExpoModulesMacros", type: "RecordMacro")

@attached(
  member,
  names: named(_assertTypesConformance),
  named(decodableKinds),
  named(decode),
  named(encode),
  named(`as`),
  named(_payloadTypeName)
)
@attached(extension, conformances: JavaScriptDecodable, JavaScriptEncodable)
public macro Union() =
  #externalMacro(module: "ExpoModulesMacros", type: "UnionMacro")

// MARK: - Events and Modules

public enum EventOptions {
  case inline
  case blocking
}

public protocol EventEmitter: AnyObject {
  var appContext: AppContext? { get }
}

/// The event dispatcher of a module or a shared object, which the `@Event` closures capture. The stand-in records each
/// event in the app context of its emitter, with the name of the method as the prefix.
public final class EventDispatcher: @unchecked Sendable {
  weak var emitter: (any EventEmitter)?

  init() {}

  private func record(_ entry: String) {
    emitter?.appContext?.emittedEvents.append(entry)
  }

  public func _dispatch(_ event: String) {
    record("dispatch:\(event)")
  }

  public func _dispatch<Payload: JavaScriptEncodable>(_ event: String, _ payload: sending Payload) {
    record("dispatch:\(event):\(payload)")
  }

  public func _dispatch<Payload>(
    _ event: String,
    _ payload: sending Payload,
    encode:
      @escaping @Sendable @JavaScriptActor (Payload, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime)
      throws -> Void
  ) {
    record("dispatch:\(event):\(payload)")
  }

  public func _dispatchInline(_ event: String) {
    record("dispatchInline:\(event)")
  }

  public func _dispatchInline<Payload: JavaScriptEncodable & ~Copyable>(
    _ event: String,
    _ payload: consuming sending Payload
  ) {
    record("dispatchInline:\(event)")
  }

  public func _dispatchInline<Payload: ~Copyable>(
    _ event: String,
    _ payload: consuming sending Payload,
    encode:
      @escaping @Sendable @JavaScriptActor (
        consuming Payload, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime
      ) throws -> Void
  ) {
    record("dispatchInline:\(event)")
  }

  @available(*, noasync)
  public func _dispatchBlocking(_ event: String) {
    record("dispatchBlocking:\(event)")
  }

  @available(*, noasync)
  public func _dispatchBlocking<Payload: JavaScriptEncodable & ~Copyable>(
    _ event: String,
    _ payload: consuming sending Payload
  ) {
    record("dispatchBlocking:\(event)")
  }

  @available(*, noasync)
  public func _dispatchBlocking<Payload: ~Copyable>(
    _ event: String,
    _ payload: consuming sending Payload,
    encode:
      @escaping @Sendable @JavaScriptActor (
        consuming Payload, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime
      ) throws -> Void
  ) {
    record("dispatchBlocking:\(event)")
  }
}

public struct ModuleDefinition {
  public init() {}
}

@resultBuilder
public struct ModuleDefinitionBuilder {
  public static func buildBlock() -> ModuleDefinition {
    return ModuleDefinition()
  }
}

public protocol AnyModule: AnyObject, AnyArgument {
  var appContext: AppContext? { get }
  static var _jsName: String { get }
  static var _classTypes: [any AnyJavaScriptClass.Type] { get }
  static var _viewTypes: [any AnyNativeView.Type] { get }

  init(appContext: AppContext)

  func definition() -> ModuleDefinition

  @JavaScriptActor
  func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws
}

extension AnyModule {
  public static var _jsName: String {
    return String(describing: self)
  }
  public static var _classTypes: [any AnyJavaScriptClass.Type] { [] }
  public static var _viewTypes: [any AnyNativeView.Type] { [] }

  public func definition() -> ModuleDefinition {
    return ModuleDefinition()
  }

  @JavaScriptActor
  public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {}
}

open class BaseModule: EventEmitter, @unchecked Sendable {
  public weak var appContext: AppContext?

  public let _eventDispatcher = EventDispatcher()

  public required init(appContext: AppContext) {
    self.appContext = appContext
    _eventDispatcher.emitter = self
  }
}

public typealias Module = AnyModule & BaseModule

/// Exercises `AnyModule` conformance from a nonisolated generic context, matching
/// `ModuleRegistry.register(moduleType:)` in `expo-modules-core`.
public func registerModule<M: AnyModule>(_ type: M.Type, appContext: AppContext) -> M {
  _ = type._jsName
  _ = type._classTypes
  _ = type._viewTypes
  return type.init(appContext: appContext)
}

@attached(accessor)
@attached(peer, names: arbitrary)
public macro Event(_ name: String? = nil, _ options: EventOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "EventMacro")

@attached(accessor)
@attached(peer, names: arbitrary)
public macro Event(_ options: EventOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "EventMacro")

@attached(
  member,
  names: named(_jsName),
  named(_classTypes),
  named(_viewTypes),
  named(appContext),
  named(init),
  named(_decorateModule),
  named(_assertTypesConformance)
)
@attached(memberAttribute)
@attached(extension, conformances: AnyModule, Sendable)
public macro ExpoModule(
  _ name: String? = nil,
  classes: [Any.Type] = [],
  views: [Any.Type] = []
) = #externalMacro(module: "ExpoModulesMacros", type: "ExpoModuleMacro")

// MARK: - ViewProps

public protocol AnyViewProps {
  associatedtype PropName: RawRepresentable, CaseIterable where PropName.RawValue == String

  associatedtype PropSet: OptionSet, Sendable where PropSet.RawValue == UInt64, PropSet.Element == PropSet

  static var allProps: PropSet { get }

  static var _eventNames: [String] { get }

  static func propSet(for name: PropName) -> PropSet

  init()

  @JavaScriptActor
  mutating func _decode(
    _ name: PropName,
    from value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws

  mutating func _bindEvents(to events: ViewEventDispatcher)
}

extension AnyViewProps {
  public mutating func _bindEvents(to events: ViewEventDispatcher) {}

  @JavaScriptActor
  @inlinable
  public static func _decodeViewProp<T: JavaScriptDecodable>(
    _ value: borrowing JavaScriptBorrowedValue,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> T {
    return try T.decode(value, in: runtime)
  }
}

public struct PropsDiff<Props: AnyViewProps> {}

/// Records the events that bound props dispatch, in place of sending them to JavaScript.
public final class ViewEventDispatcher: @unchecked Sendable {
  public private(set) var events: [String] = []

  public init() {}

  public func dispatch(_ name: String) {
    events.append(name)
  }

  public func dispatch<Payload: JavaScriptEncodable>(_ name: String, _ payload: sending Payload) {
    events.append("\(name): \(payload)")
  }
}

@attached(
  member,
  names: named(PropName),
  named(PropSet),
  named(_eventNames),
  named(Diff),
  named(init),
  named(_resetViewProp)
)
@attached(
  extension,
  conformances: AnyViewProps,
  names: named(allProps),
  named(propSet),
  named(_decode),
  named(_bindEvents)
)
public macro ViewProps() =
  #externalMacro(module: "ExpoModulesMacros", type: "ViewPropsMacro")

@attached(
  member,
  names: named(PropName),
  named(PropSet),
  named(_eventNames),
  named(Diff),
  named(init),
  named(_resetViewProp),
  named(base)
)
@attached(
  extension,
  conformances: AnyViewProps,
  names: named(allProps),
  named(propSet),
  named(_decode),
  named(_bindEvents)
)
public macro ViewProps<Base: AnyViewProps>(extending base: Base.Type) =
  #externalMacro(module: "ExpoModulesMacros", type: "ViewPropsMacro")

// MARK: - Shared objects

/// The protocol of the classes with a JavaScript class, with the hooks that core calls when it builds the class.
/// `SharedObject` implements them, and the `@JSClass` expansion of a root class. The members of a root that core reads
/// off the main actor are `nonisolated`, which `-default-isolation MainActor` checks.
public protocol AnyJavaScriptClass: AnyObject {
  static var _jsName: String { get }

  static var _jsClassType: (any AnyJavaScriptClass.Type)? { get }

  static var _jsSuperclassType: (any AnyJavaScriptClass.Type)? { get }

  @JavaScriptActor
  static func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws

  @JavaScriptActor
  static func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws

  @JavaScriptActor
  static func _constructInstance(
    this: borrowing JavaScriptValue,
    arguments: borrowing JavaScriptValuesBuffer,
    in runtime: JavaScriptRuntime
  ) throws -> (any AnyJavaScriptClass)?
}

// Core reads the native instance from the native state of its JavaScript object, for the receiver of an instance
// binding and to decode an argument, so a root `@JSClass` class only declares the conformance. This stand-in can't read
// it.
extension AnyJavaScriptClass {
  @JavaScriptActor
  public static func _native(from object: borrowing JavaScriptObject) throws -> Self {
    throw DecodingError()
  }
}

extension JavaScriptDecodable where Self: AnyJavaScriptClass {
  @JavaScriptActor
  public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws
    -> Self
  {
    throw DecodingError()
  }
}

/// The protocol of the shared objects, which the `@SharedObject` expansion adds to a class that doesn't conform yet.
/// The one in core has requirements, which `SharedObject` implements. This stand-in leaves them out.
public protocol AnySharedObject: AnyJavaScriptClass {}

/// The base class of the shared objects, with the hooks that the `@SharedObject` expansion overrides. The base
/// class has no JavaScript class in the chain of a `@SharedObject` class, so `_jsClassType` and `_jsSuperclassType`
/// return `nil`.
open class SharedObject: AnySharedObject, EventEmitter {
  public weak var appContext: AppContext?

  public let _eventDispatcher = EventDispatcher()

  public init() {
    _eventDispatcher.emitter = self
  }

  open class var _jsName: String {
    return String(describing: self)
  }

  open class var _jsClassType: (any AnyJavaScriptClass.Type)? {
    return nil
  }

  open class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
    return nil
  }

  @JavaScriptActor
  open class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {}

  @JavaScriptActor
  open class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {}

  @JavaScriptActor
  public static func native<T: SharedObject>(
    from object: borrowing JavaScriptObject,
    as type: T.Type
  ) throws -> T {
    throw DecodingError()
  }

  @JavaScriptActor
  public static func native<T: SharedObject>(
    from object: borrowing JavaScriptObject,
    in runtime: borrowing JavaScriptRuntime,
    as type: T.Type
  ) throws -> T {
    if case .number(let tag) = object.storage.properties["__nativeTag"],
      let state = MountedViews.viewsForJavaScriptThread[Int(tag)] as? T
    {
      return state
    }
    throw DecodingError()
  }

  @JavaScriptActor
  public static func reference<T: SharedObject>(
    from object: borrowing JavaScriptObject,
    in runtime: borrowing JavaScriptRuntime,
    as type: T.Type
  ) throws -> SharedObjectReference<T> {
    if case .number(let tag) = object.storage.properties["__nativeTag"] {
      return SharedObjectReference(viewTag: Int(tag))
    }
    throw DecodingError()
  }

  @JavaScriptActor
  open class func _constructInstance(
    this: borrowing JavaScriptValue,
    arguments: borrowing JavaScriptValuesBuffer,
    in runtime: JavaScriptRuntime
  ) throws -> (any AnyJavaScriptClass)? {
    return nil
  }
}

public struct SharedObjectReference<Object: SharedObject>: @unchecked Sendable {
  private let object: Object?
  private let viewTag: Int

  internal init(object: Object) {
    self.object = object
    self.viewTag = 0
  }

  internal init(viewTag: Int) {
    self.object = nil
    self.viewTag = viewTag
  }

  @MainActor
  public func call<Result: ~Copyable>(
    _ body: @MainActor (Object) async throws -> sending Result
  ) async throws -> sending Result {
    let target: Object
    if let object {
      target = object
    } else if let state = MountedViews.views[viewTag] as? Object {
      target = state
    } else {
      throw DecodingError()
    }
    return try await body(target)
  }
}

open class SharedRef<RefType>: SharedObject {
  public let ref: RefType

  public init(_ ref: RefType) {
    self.ref = ref
  }
}

@MainActor
open class ViewState<Props: AnyViewProps>: SharedObject, ObservableObject {
  @usableFromInline
  internal final var decodedProps: DecodedViewProps<Props>?

  public required override init() {
    super.init()
  }

  @inlinable
  public var props: Props {
    _read {
      if let decodedProps {
        yield decodedProps.props
      } else {
        yield Props()
      }
    }
  }

  open func didUpdateProps(_ diff: PropsDiff<Props>) {}
}

@attached(
  member,
  names: named(_jsName),
  named(_jsClassType),
  named(_jsSuperclassType),
  named(_decorateClass),
  named(_constructInstance),
  named(_assertTypesConformance)
)
@attached(memberAttribute)
@attached(extension, conformances: AnySharedObject, Sendable)
public macro SharedObject(_ name: String? = nil) =
  #externalMacro(module: "ExpoModulesMacros", type: "SharedObjectMacro")

// MARK: - JavaScript classes

/// The options of `@JS`, which the declaration takes.
public enum JSOptions {
  case concurrent
  case withAsync(String)
  case cached
}

@attached(peer, names: arbitrary)
public macro JS(_ jsName: String? = nil, _ options: JSOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "JSMacro")

@attached(peer, names: arbitrary)
public macro JS(_ options: JSOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "JSMacro")

@attached(peer, names: arbitrary)
public macro JS(symbol: JavaScriptSymbol.WellKnown, _ options: JSOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "JSMacro")

@attached(peer, names: arbitrary)
public macro JS(symbol: String, _ options: JSOptions...) =
  #externalMacro(module: "ExpoModulesMacros", type: "JSMacro")

/// The body of a `@JS` function, or of the getter or setter of a `@JS` property, that is written in JavaScript. The
/// string is the body of a JavaScript function with the parameters of the member, which gets the object as `this` when
/// JavaScript calls the member.
@freestanding(expression)
public macro script(_ body: String) -> Never =
  #externalMacro(module: "ExpoModulesMacros", type: "ScriptMacro")

@attached(
  member,
  conformances: AnyJavaScriptClass,
  AnySharedObject,
  names: named(_jsName),
  named(_jsClassType),
  named(_jsSuperclassType),
  named(_decorateClass),
  named(_constructInstance),
  named(_assertTypesConformance)
)
@attached(memberAttribute)
@attached(extension, conformances: AnyJavaScriptClass, JavaScriptDecodable, Sendable)
public macro JSClass(_ name: String? = nil) =
  #externalMacro(module: "ExpoModulesMacros", type: "JSClassMacro")

// MARK: - Views

public class AppContext: @unchecked Sendable {
  private let _runtime: JavaScriptRuntime
  public var emittedEvents: [String] = []

  public init(runtime: JavaScriptRuntime = JavaScriptRuntime()) {
    self._runtime = runtime
  }

  public var runtime: JavaScriptRuntime {
    get throws {
      return _runtime
    }
  }
}

/// The props of a UIKit view, which `ExpoNativeView` holds.
public final class DecodedViewProps<Props: AnyViewProps> {
  public let props: Props

  public init(props: Props) {
    self.props = props
  }
}

/// The base class of the UIKit views. In core, it's a `UIView` subclass, so it's isolated to the main actor.
@MainActor
open class ExpoNativeView {
  public private(set) weak var appContext: AppContext?

  @usableFromInline
  internal final var decodedProps: AnyObject?

  public init(appContext: AppContext? = nil) {
    self.appContext = appContext
  }
}

@MainActor
public protocol AnyNativeView {
  associatedtype Props: AnyViewProps

  nonisolated static var _jsName: String { get }

  nonisolated static var _hasJSMembers: Bool { get }

  @JavaScriptActor
  static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws
}

extension AnyNativeView {
  public nonisolated static var _jsName: String {
    return String(describing: self)
  }

  public nonisolated static var _hasJSMembers: Bool {
    return false
  }

  @JavaScriptActor
  public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {}
}

/// The mounted UIKit views by their React tag, in place of the component view registry of React Native.
@MainActor
public enum MountedViews {
  public static var views: [Int: AnyObject] = [:]

  /// The views that the synchronous properties find on the JavaScript thread. Core keeps them behind a lock.
  public nonisolated(unsafe) static var viewsForJavaScriptThread: [Int: AnyObject] = [:]
}

/// The mutex of a `nonisolated` stored `@JS` property of a view, which `@_MutexStored` declares.
public typealias _Mutex<Value: Sendable> = Mutex<Value>

/// A mounted view. It decodes from the host instance of the view, reading the tag from `__nativeTag`, and finds the
/// view on the main actor.
public struct NativeViewReference<View: AnyNativeUIKitView>: Sendable, JavaScriptDecodable {
  public let tag: Int

  public static var decodableKinds: JavaScriptValueKinds {
    return .object
  }

  @JavaScriptActor
  public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws
    -> Self
  {
    guard case .number(let tag) = try value.asObject(in: runtime).storage.properties["__nativeTag"] else {
      throw DecodingError()
    }
    return Self(tag: Int(tag))
  }

  @MainActor
  public func call<Result>(_ body: @MainActor (View) async throws -> sending Result) async throws -> sending Result {
    guard let view = MountedViews.views[tag] as? View else {
      throw DecodingError()
    }
    return try await body(view)
  }

  /// Finds the mounted view and calls `body` with it on the current thread, for a synchronous property. Like core's,
  /// it isn't isolated, so the binding calls the property in the isolation of the closure.
  public func withMountedView<Result>(_ body: (View) throws -> Result) throws -> Result {
    guard let view = MountedViews.viewsForJavaScriptThread[tag] as? View else {
      throw DecodingError()
    }
    return try body(view)
  }
}

@MainActor
public protocol AnyNativeUIKitView: AnyNativeView, AnyObject {
  func didUpdateProps(_ diff: PropsDiff<Props>)
}

extension AnyNativeUIKitView {
  public func didUpdateProps(_ diff: PropsDiff<Props>) {}

  @inlinable
  public var props: Props {
    _read {
      if let decodedProps = unsafeDowncast(self, to: ExpoNativeView.self).decodedProps {
        yield unsafeDowncast(decodedProps, to: DecodedViewProps<Props>.self).props
      } else {
        yield Props()
      }
    }
  }
}

public struct ExpoSwiftUI {}

extension ExpoSwiftUI {
  /// The React children of a SwiftUI view. The stand-in has none.
  public struct Children {
    public init() {}
  }
}

// The conformance is in an extension, so it doesn't isolate the type to the main actor.
extension ExpoSwiftUI.Children: SwiftUI.View {
  public var body: some SwiftUI.View {
    EmptyView()
  }
}

@MainActor
public protocol AnyNativeSwiftUIView: AnyNativeView, SwiftUI.View {
  associatedtype StateType = Void

  init(props: Props, children: ExpoSwiftUI.Children, appContext: AppContext?)
  init(props: Props, state: StateType, children: ExpoSwiftUI.Children, appContext: AppContext?)
}

extension AnyNativeSwiftUIView where StateType == Void {
  public init(props: Props, state: Void, children: ExpoSwiftUI.Children, appContext: AppContext?) {
    self.init(props: props, children: children, appContext: appContext)
  }
}

extension AnyNativeSwiftUIView where StateType: ViewState<Props> {
  public init(props: Props, children: ExpoSwiftUI.Children, appContext: AppContext?) {
    self.init(props: props, state: StateType(), children: children, appContext: appContext)
  }

  public nonisolated static var _hasJSMembers: Bool {
    return StateType._jsClassType != nil
  }

  @JavaScriptActor
  public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
    guard let classType = StateType._jsClassType else {
      return
    }
    var chain: [any AnyJavaScriptClass.Type] = []
    var current: (any AnyJavaScriptClass.Type)? = classType
    while let type = current {
      chain.append(type)
      current = type._jsSuperclassType
    }
    try chain[0]._decorateClass(prototype: prototype, in: runtime)
    guard chain.count > 1 else {
      return
    }
    for type in chain.dropFirst() {
      let ancestor = runtime.createObject()
      try type._decorateClass(prototype: ancestor, in: runtime)
      for (key, value) in ancestor.storage.properties where prototype.storage.properties[key] == nil {
        prototype.storage.properties[key] = value
      }
      for name in ancestor.storage.boundFunctions where !prototype.storage.boundFunctions.contains(name) {
        prototype.storage.boundFunctions.append(name)
      }
      for name in ancestor.storage.boundSymbols where !prototype.storage.boundSymbols.contains(name) {
        prototype.storage.boundSymbols.append(name)
      }
      for name in ancestor.storage.definedProperties where !prototype.storage.definedProperties.contains(name) {
        prototype.storage.definedProperties.append(name)
      }
      for name in ancestor.storage.lazyProperties where !prototype.storage.lazyProperties.contains(name) {
        prototype.storage.lazyProperties.append(name)
      }
    }
  }
}

@attached(
  member,
  names: named(Props),
  named(_jsName),
  named(props),
  named(children),
  named(appContext),
  named(init),
  named(_hasJSMembers),
  named(_decorateView),
  named(_assertTypesConformance)
)
@attached(memberAttribute)
@attached(extension, conformances: AnyNativeUIKitView, AnyNativeSwiftUIView)
public macro ExpoView<Props: AnyViewProps>(_ name: String? = nil) =
  #externalMacro(module: "ExpoModulesMacros", type: "ExpoViewMacro")

@attached(
  member,
  names: named(Props),
  named(StateType),
  named(_jsName),
  named(props),
  named(state),
  named(children),
  named(appContext),
  named(init)
)
@attached(extension, conformances: AnyNativeSwiftUIView)
public macro ExpoView<Props: AnyViewProps, State: ViewState<Props>>(_ name: String? = nil) =
  #externalMacro(module: "ExpoModulesMacros", type: "ExpoViewMacro")

@attached(peer, names: prefixed(_))
@attached(accessor, names: named(init), named(get), named(set))
public macro _MutexStored() = #externalMacro(module: "ExpoModulesMacros", type: "MutexStoredMacro")

// MARK: - Generic use, as in `ViewPropsDecoder`

/// Decodes the given values into a copy of `props`, from generic code on the JavaScript actor, as
/// `ViewPropsDecoder` does. A `nil` value is the `null` that React sends for a removed prop. Returns the
/// props and the bits of the props that changed.
@JavaScriptActor
public func decoding<Props: AnyViewProps>(
  _ props: Props,
  _ values: [(Props.PropName, Double?)]
) throws -> (props: Props, changed: UInt64) {
  var props = props
  var changed = Props.PropSet()
  let runtime = JavaScriptRuntime()
  for (name, number) in values {
    try props._decode(name, from: JavaScriptBorrowedValue(number: number), in: runtime)
    changed.insert(Props.propSet(for: name))
  }
  return (props, changed.rawValue)
}

/// Returns new props with the events bound to the given dispatcher, from generic code with no isolation,
/// as `ViewPropsDecoder` makes the first props of a view.
public func bindingEvents<Props: AnyViewProps>(of type: Props.Type, to dispatcher: ViewEventDispatcher) -> Props {
  var props = Props()
  props._bindEvents(to: dispatcher)
  return props
}

/// The names of the value props and of the events, from generic code with no isolation.
public func propNames<Props: AnyViewProps>(of type: Props.Type) -> [String] {
  let valueProps = Props.PropName.allCases.filter { !Props.propSet(for: $0).isEmpty }.map(\.rawValue)
  assert(Props.allProps.rawValue.nonzeroBitCount == valueProps.count)
  return valueProps + Props._eventNames
}

// MARK: - Generic use of views

/// Applies the props to a UIKit view and calls its `didUpdateProps(_:)` through the `AnyNativeUIKitView`
/// requirement, as `applyDecodedProps` does.
@MainActor
public func applying<View: AnyNativeUIKitView>(_ props: View.Props, to view: View) {
  unsafeDowncast(view, to: ExpoNativeView.self).decodedProps = DecodedViewProps(props: props)
  view.didUpdateProps(PropsDiff())
}

/// Creates a SwiftUI view through the `AnyNativeSwiftUIView` requirement, as `ExpoSwiftUI.NativeChild.content`
/// does.
@MainActor
public func makingView<Content: AnyNativeSwiftUIView>(
  _ type: Content.Type,
  props: Content.Props,
  appContext: AppContext?
) -> Content {
  return Content(props: props, children: ExpoSwiftUI.Children(), appContext: appContext)
}

@MainActor
public func makingStatefulView<Content: AnyNativeSwiftUIView>(
  _ type: Content.Type,
  props: Content.Props,
  state: Content.StateType,
  appContext: AppContext?
) -> Content {
  return Content(props: props, state: state, children: ExpoSwiftUI.Children(), appContext: appContext)
}

/// The name that a view registers under, from generic code with no isolation.
public func jsName<View: AnyNativeView>(of type: View.Type) -> String {
  return View._jsName
}

// MARK: - Generic use of records and unions

@JavaScriptActor
public func roundTrip<Value: JavaScriptDecodable & JavaScriptEncodable>(
  _ value: Value,
  in runtime: JavaScriptRuntime
) throws -> Value {
  let encoded = try Value.encode(value, in: runtime)
  return try encoded.withBorrowedValue(in: runtime) { borrowed in
    return try Value.decode(borrowed, in: runtime)
  }
}

@JavaScriptActor
public func decodeValue<Value: JavaScriptDecodable>(
  _ type: Value.Type,
  from storage: JSStorage,
  in runtime: JavaScriptRuntime
) throws -> Value {
  return try Value.decode(JavaScriptBorrowedValue(storage: storage), in: runtime)
}

@JavaScriptActor
public func encodeValue<Value: JavaScriptEncodable>(
  _ value: Value,
  in runtime: JavaScriptRuntime
) throws -> JSStorage {
  return try Value.encode(value, in: runtime).storage
}
