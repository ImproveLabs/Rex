import SwiftDiagnostics

/// A `DiagnosticMessage` emitted by an Expo macro with a stable identifier.
/// Conforming types automatically supply `diagnosticID` in the `"ExpoModulesMacros"` domain and
/// expose `id` directly so `ExpoModulesCLI` can report it without reflecting on
/// `SwiftDiagnostics.MessageID`.
public protocol ExpoDiagnosticMessage: DiagnosticMessage {
  var id: String { get }
}

extension ExpoDiagnosticMessage {
  public var diagnosticID: MessageID {
    MessageID(domain: "ExpoModulesMacros", id: id)
  }
}
