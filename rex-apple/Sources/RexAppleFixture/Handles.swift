import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization
#if canImport(ExpoModulesCore)
import ExpoModulesCore

// Expo's `SharedRef` isn't `Sendable` (its `@SharedObject` macro makes each subclass `@unchecked Sendable`), and
// Expo's JavaScript half sends an event's payload, and an async or `@MainActor` member's arguments, across
// isolation. This module's objects are immutable, so it declares them shareable.
extension SharedRef: @retroactive @unchecked Sendable {}
#endif

/// A plain object a module hands Rust by reference (`SharedRef<Token>`): nothing Rex knows. Each one is listed in
/// `Liveness` while it lives, so a test can ask whether a reference Rust holds keeps it alive.
nonisolated public final class Token: Sendable {
  public let name: String

  public init(name: String) {
    self.name = name
    Liveness.born(name, self)
  }
}

/// An object of another class, to pass where a `Token` is declared.
nonisolated public final class Stranger: Sendable {
  public let name: String

  public init(name: String) {
    self.name = name
    Liveness.born(name, self)
  }
}

/// The objects alive now, by name, held weakly.
nonisolated enum Liveness {
  final class Weak: @unchecked Sendable {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
  }

  static let objects = Mutex<[String: Weak]>([:])

  static func born(_ name: String, _ object: AnyObject) {
    objects.withLock { $0[name] = Weak(object) }
  }

  static func isAlive(_ name: String) -> Bool {
    objects.withLock { $0[name]?.object != nil }
  }
}

/// Platform objects between Swift and Rust (DESIGN.md, "Platform objects"; `tests/shared_refs.rs`): a `SharedRef<T>`
/// as a member's parameter and result, a property, a closure's parameter and result, and an event's payload.
@RexModule
public final class Handles {
  private let kept = Mutex<SharedRef<Token>?>(nil)
  private let described = Mutex(0)

  @Event var onToken: (SharedRef<Token>) -> Void

  @Rex func makeToken(name: String) -> SharedRef<Token> {
    SharedRef(Token(name: name))
  }

  @Rex func maybeToken(name: String?) -> SharedRef<Token>? {
    name.map { SharedRef(Token(name: $0)) }
  }

  @Rex func makeStranger(name: String) -> SharedRef<Stranger> {
    SharedRef(Stranger(name: name))
  }

  /// The token's name, or "none". Counts the calls that ran (`describedCount`), so a test sees a refused one didn't.
  @Rex func tokenName(_ token: SharedRef<Token>?) -> String {
    described.withLock { $0 += 1 }
    return token?.ref.name ?? "none"
  }

  @Rex var describedCount: Int {
    described.withLock { $0 }
  }

  /// Whether the object named `name` is alive.
  @Rex func isAlive(name: String) -> Bool {
    Liveness.isAlive(name)
  }

  /// Keeps a token for later (`heldToken`), or lets the kept one go.
  @Rex func hold(_ token: SharedRef<Token>?) {
    kept.withLock { $0 = token }
  }

  @Rex func heldToken() -> SharedRef<Token>? {
    kept.withLock { $0 }
  }

  @Rex var current: SharedRef<Token>? {
    kept.withLock { $0 }
  }

  /// Whether `token` carries the object the module holds.
  @Rex func isHeld(_ token: SharedRef<Token>) -> Bool {
    kept.withLock { $0?.ref === token.ref }
  }

  /// Lends a new token to the Rust closure for the call.
  @Rex func withToken(name: String, use: (SharedRef<Token>) throws -> String) throws -> String {
    try use(SharedRef(Token(name: name)))
  }

  /// A token the Rust closure gives, by name, or "null".
  @Rex func fromClosure(make: () throws -> SharedRef<Token>?) throws -> String {
    try make()?.ref.name ?? "null"
  }

  @Rex func announceToken(name: String) {
    onToken(SharedRef(Token(name: name)))
  }

  /// An async member's parameter: decoded before the task starts, which keeps its own reference.
  @Rex func nameLater(_ token: SharedRef<Token>) async -> String {
    await Task.yield()
    return token.ref.name
  }

  /// An async member's result: Rust adopts the retain Swift gives when the call completes, awaited or not.
  @Rex func tokenLater(name: String) async -> SharedRef<Token> {
    await Task.yield()
    return SharedRef(Token(name: name))
  }

  @Rex func maybeTokenLater(name: String?) async -> SharedRef<Token>? {
    await Task.yield()
    return name.map { SharedRef(Token(name: $0)) }
  }

  /// A sync `@MainActor` member's result, which Rust gets in its async form (and in place on the main thread).
  @MainActor @Rex func tokenOnMain(name: String) -> SharedRef<Token> {
    SharedRef(Token(name: name))
  }

  /// A sync `@MainActor` member's parameter: Rust's async form keeps the object until the main queue runs the member.
  @MainActor @Rex func nameOnMain(_ token: SharedRef<Token>) -> String {
    token.ref.name
  }
}
