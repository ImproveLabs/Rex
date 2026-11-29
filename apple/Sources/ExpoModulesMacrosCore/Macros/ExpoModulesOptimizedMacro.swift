import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

// MARK: - ExpoModulesOptimizedMacro

/// Implementation of the `@OptimizedFunction` attached macro.
/// Generates a peer function that returns `OptimizedFunctionDescriptor` for use with
/// the `Function("name", descriptor)` or `AsyncFunction("name", descriptor)` overload.
///
/// Usage:
///
///     @OptimizedFunction
///     private func addNumbers(a: Double, b: Double) -> Double {
///         return a + b
///     }
///
/// generates a peer function:
///
///     private func addNumbers() -> OptimizedFunctionDescriptor {
///         return OptimizedSyncFunctionDefinition.createDescriptor(
///             typeEncoding: "d@?dd",
///             argsCount: 2,
///             block: (addNumbers as @convention(block) (Double, Double) -> Double) as AnyObject
///         )
///     }
///
/// Then use in definition(): `Function("addNumbers", addNumbers())`
public struct OptimizedFunctionAttachedMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
      throw MacroExpansionErrorMessage(
        "@OptimizedFunction can only be attached to function declarations"
      )
    }

    if funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil {
      throw MacroExpansionErrorMessage(
        "@OptimizedFunction cannot be applied to 'async' functions"
      )
    }

    if funcDecl.genericParameterClause != nil || funcDecl.genericWhereClause != nil {
      throw MacroExpansionErrorMessage(
        "@OptimizedFunction cannot be applied to generic functions"
      )
    }

    if isTypeLevel(funcDecl.modifiers) {
      throw MacroExpansionErrorMessage(
        "@OptimizedFunction cannot be applied to 'static' or 'class' functions"
      )
    }

    let functionName = funcDecl.name.text

    var paramTypes: [String] = []
    for param in funcDecl.signature.parameterClause.parameters {
      if param.ellipsis != nil {
        throw MacroExpansionErrorMessage(
          "@OptimizedFunction cannot be applied to functions with variadic parameters"
        )
      }
      paramTypes.append(param.type.trimmedDescription)
    }

    let returnType = funcDecl.signature.returnClause?.type.trimmedDescription ?? "Void"
    let functionThrows = ThrowingKind(funcDecl.signature.effectSpecifiers?.throwsClause) != .none
    let typeEncoding = try generateTypeEncoding(returnType: returnType, paramTypes: paramTypes)
    let implFuncName = funcDecl.name.text
    let blockParamTypes = paramTypes.joined(separator: ", ")
    let argNames = (0..<paramTypes.count).map { "arg\($0)" }.joined(separator: ", ")

    let peerFunc: DeclSyntax

    if functionThrows {
      let isVoid = returnType == "Void" || returnType == "()"
      let implType =
        paramTypes.isEmpty
        ? "() throws -> \(returnType)" : "(\(blockParamTypes)) throws -> \(returnType)"
      let wrapperType =
        paramTypes.isEmpty
        ? "@convention(block) () -> \(returnType)"
        : "@convention(block) (\(blockParamTypes)) -> \(returnType)"
      let closureArgs = paramTypes.isEmpty ? "" : " \(argNames) in"
      let implCall = paramTypes.isEmpty ? "_impl()" : "_impl(\(argNames))"
      let tryExpr = isVoid ? "try \(implCall)" : "return try \(implCall)"
      let unreachable = isVoid ? "" : "\n      fatalError(\"Unreachable\")"

      peerFunc = """
        private func \(raw: functionName)() -> OptimizedFunctionDescriptor {
          let _impl: \(raw: implType) = \(raw: implFuncName)
          let _wrapper: \(raw: wrapperType) = {\(raw: closureArgs)
            do {
              \(raw: tryExpr)
            } catch {
              let nsError: NSError
              if let expoError = error as? Exception {
                nsError = NSError(domain: "dev.expo.modules", code: 0, userInfo: [
                  "name": expoError.name,
                  "code": expoError.code,
                  "message": expoError.debugDescription,
                ])
              } else {
                nsError = error as NSError
              }
              let exception = NSException(
                name: NSExceptionName(nsError.userInfo["name"] as? String ?? "SwiftError"),
                reason: nsError.userInfo["message"] as? String ?? nsError.localizedDescription,
                userInfo: nsError.userInfo
              )
              exception.raise()\(raw: unreachable)
            }
          }
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "\(raw: typeEncoding)",
            argsCount: \(raw: String(paramTypes.count)),
            block: _wrapper as AnyObject
          )
        }
        """
    } else {
      peerFunc = """
        private func \(raw: functionName)() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "\(raw: typeEncoding)",
            argsCount: \(raw: String(paramTypes.count)),
            block: (\(raw: implFuncName) as @convention(block) (\(raw: blockParamTypes)) -> \(raw: returnType)) as AnyObject
          )
        }
        """
    }

    return [peerFunc]
  }
}
