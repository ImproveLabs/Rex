@_spi(PluginMessage) import SwiftCompilerPluginMessageHandling
import SwiftSyntaxMacros

/// The macros of the Rex plugin, by implementation type name. The declarations in RexCore name them
/// with `#externalMacro(module: "RexMacros", type: ...)`.
public let rexProvidedMacros: [String: Macro.Type] = [
  "RexExpoModuleMacro": RexExpoModuleMacro.self,
  "RexModuleMacro": RexModuleMacro.self,
  "RexMemberMacro": RexMemberMacro.self,
  "RexExpoRecordMacro": RexExpoRecordMacro.self,
  "RexRecordMacro": RexRecordMacro.self,
  "RexExpoUnionMacro": RexExpoUnionMacro.self,
  "RexUnionMacro": RexUnionMacro.self,
  "RexSpecMacro": RexSpecMacro.self,
  "RexExpoSpecMacro": RexExpoSpecMacro.self,
  "RexNodeRecordMacro": RexNodeRecordMacro.self,
]

/// Runs the compiler plugin server of the Rex macros on stdin and stdout.
public func runRexPluginServer() throws {
  let connection = try StandardIOMessageConnection()
  let listener = CompilerPluginMessageListener(connection: connection, provider: RexMacroProvider())
  try listener.main()
}

private struct RexMacroProvider: PluginProvider {
  func resolveMacro(moduleName: String, typeName: String) throws -> Macro.Type {
    guard moduleName == "RexMacros", let type = rexProvidedMacros[typeName] else {
      throw RexUnknownMacro(description: "macro implementation type '\(moduleName).\(typeName)' is not a Rex macro")
    }
    return type
  }
}

private struct RexUnknownMacro: Error, CustomStringConvertible {
  let description: String
}
