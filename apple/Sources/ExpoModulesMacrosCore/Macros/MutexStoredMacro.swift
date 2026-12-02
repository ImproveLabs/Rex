import SwiftSyntax
import SwiftSyntaxMacros

/// Peer and accessor macro that `@ExpoView` adds to a `nonisolated` stored `@JS` property of a UIKit view, as
/// `@Observable` adds `@ObservationTracked` (see `viewMemberAttribute(for:)`). Authors don't write it. JavaScript
/// reads and writes the property on the JavaScript thread, and the view on the main thread, so the macro keeps the
/// value in a mutex that both threads can use:
///
///   @JS nonisolated var position: Double = 0
///
/// expands to:
///
///   @JS nonisolated var position: Double = 0 {
///     @storageRestrictions(initializes: _position)
///     init(initialValue) {
///       _position = _Mutex(initialValue)
///     }
///     get {
///       _position.withLock { $0 }
///     }
///     set {
///       _position.withLock { $0 = newValue }
///     }
///   }
///
///   private let _position: _Mutex<Double>
///
/// The accessors make the property computed, so the compiler accepts `nonisolated` on it. The `init` accessor takes
/// the initial value, and also a value that an initializer of the view sets. `_Mutex` is a typealias of core for its
/// `Mutex`, which requires the value to be `Sendable`. The expansion doesn't name `Mutex`: core's `Mutex` is
/// deprecated from iOS 18, and a file that imports the Synchronization framework sees two types with that name. A
/// reference through the typealias has neither problem. Each read and each write takes the lock once, so
/// `position += 1` isn't atomic.
///
/// The macro gets the type of the mutex from the type annotation or from a literal initial value. It expands to
/// nothing on a declaration without one property, with `willSet` or `didSet`, or without such a type: `@ExpoView`
/// doesn't add it there, and `@JS` reports these properties (see `storedViewPropertyProblem(of:)`).
public struct MutexStoredMacro: PeerMacro, AccessorMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let storage = StoredProperty(declaration) else {
      return []
    }
    return ["private let \(raw: storage.name): _Mutex<\(raw: storage.valueType)>"]
  }

  public static func expansion(
    of node: AttributeSyntax,
    providingAccessorsOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AccessorDeclSyntax] {
    guard let storage = StoredProperty(declaration) else {
      return []
    }
    return [
      """
      @storageRestrictions(initializes: \(raw: storage.name))
      init(initialValue) {
        \(raw: storage.name) = _Mutex(initialValue)
      }
      """,
      "get { \(raw: storage.name).withLock { $0 } }",
      "set { \(raw: storage.name).withLock { $0 = newValue } }",
    ]
  }
}

/// The mutex of a property: its name, the name of the property with a `_` prefix, and the type of its value.
private struct StoredProperty {
  let name: String
  let valueType: String

  init?(_ declaration: some DeclSyntaxProtocol) {
    guard let varDecl = declaration.as(VariableDeclSyntax.self),
      varDecl.bindingSpecifier.tokenKind == .keyword(.var),
      mutexStorageProblem(of: varDecl) == nil,
      let binding = varDecl.bindings.first,
      let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
      let valueType = mutexStorageValueType(of: binding)
    else {
      return nil
    }
    self.name = "_\(withoutBackticks(identifier.text))"
    self.valueType = valueType
  }
}
