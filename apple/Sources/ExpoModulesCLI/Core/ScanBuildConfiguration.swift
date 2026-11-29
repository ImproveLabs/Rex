import SwiftDiagnostics
import SwiftIfConfig
import SwiftSyntax

/// The build configuration that `#if` conditions are evaluated against during a scan, built from
/// the CLI's `--platform` and `--define` options. The scan is static: it knows the target OS and
/// the spelled compilation flags, and nothing else. Every condition it cannot answer throws, which
/// `evaluateIfConfigDecl(_:in:)` turns into an unknown value plus a diagnostic, so an unanswerable
/// `#if` leaves the whole `#if` block inactive and surfaces a warning instead of guessing.
struct ScanBuildConfiguration: BuildConfiguration {
  /// The target OS name to answer `os(...)` with, as spelled in the condition (`iOS`, `macOS`,
  /// `tvOS`, `watchOS`, `visionOS`; compared case-insensitively). A scan without a target OS runs
  /// without a configuration at all (the platform-agnostic union scan), so this is always known.
  let platform: String

  /// The conditional compilation flags treated as set, from repeated `--define` options.
  let defines: Set<String>

  func isCustomConditionSet(name: String) throws -> Bool {
    return defines.contains(name)
  }

  func isActiveTargetOS(name: String) throws -> Bool {
    return name.lowercased() == platform.lowercased()
  }

  /// The scan evaluates only Apple OSes, which all produce Mach-O, as `objectFormat(...)` spells it.
  func isActiveTargetObjectFormat(name: String) throws -> Bool {
    return name == "MachO"
  }

  // MARK: - Unanswerable conditions

  // These vary within a single platform's build (device vs simulator, arm64 vs x86_64) or depend
  // on the consumer's toolchain, so a static scan has no correct answer. Throwing makes the region
  // inactive and emits a warning naming the condition.

  func hasFeature(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate 'hasFeature(\(name))' in a static scan")
  }

  func hasAttribute(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate 'hasAttribute(\(name))' in a static scan")
  }

  func canImport(importPath: [(TokenSyntax, String)], version: CanImportVersion) throws -> Bool {
    let module = importPath.map(\.1).joined(separator: ".")

    // A curated set of SDK frameworks is answerable from the target platform alone. Everything
    // else (arbitrary modules, submodule paths, versioned checks) stays unanswerable: a wrong
    // "yes" would surface a declaration that doesn't exist in the real build.
    guard importPath.count == 1,
      case .unversioned = version,
      let frameworkPlatforms = sdkFrameworkPlatforms[module]
    else {
      throw ScanConfigurationError("cannot evaluate 'canImport(\(module))' in a static scan")
    }
    return frameworkPlatforms.contains(platform.lowercased())
  }

  func isActiveTargetArchitecture(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate 'arch(\(name))' in a static scan")
  }

  func isActiveTargetEnvironment(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate 'targetEnvironment(\(name))' in a static scan")
  }

  func isActiveTargetRuntime(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate '_runtime(\(name))' in a static scan")
  }

  func isActiveTargetPointerAuthentication(name: String) throws -> Bool {
    throw ScanConfigurationError("cannot evaluate '_ptrauth(\(name))' in a static scan")
  }

  // MARK: - Fixed answers

  // Non-throwing protocol requirements, so they need a value. These are constant across Apple
  // targets (the only ones Expo modules compile for), except the versions, which assume a current
  // toolchain; a module class gated on a *lower* Swift version would be wrongly included, which is
  // rare enough to accept for a scan.

  var targetPointerBitWidth: Int { 64 }
  var targetAtomicBitWidths: [Int] { [32, 64, 128] }
  var endianness: Endianness { .little }
  var languageVersion: VersionTuple { VersionTuple(6) }
  var compilerVersion: VersionTuple { VersionTuple(6, 2) }
}

/// The platforms (lowercased, as compared against `--platform`) that ship each of a curated set of
/// Apple SDK frameworks, so `canImport` of one is answerable from the platform alone. The list is
/// deliberately small and high-confidence: it covers the frameworks realistically used to gate a
/// module class, and a framework missing here degrades to the skip-with-warning path rather than a
/// wrong answer.
private let sdkFrameworkPlatforms: [String: Set<String>] = [
  "UIKit": ["ios", "tvos", "watchos", "visionos"],
  "AppKit": ["macos"],
  "SwiftUI": ["ios", "macos", "tvos", "watchos", "visionos"],
  "WatchKit": ["watchos"],
  "TVUIKit": ["tvos"],
  "WebKit": ["ios", "macos", "visionos"],
  "SafariServices": ["ios", "macos", "visionos"],
  "ARKit": ["ios", "visionos"],
  "RealityKit": ["ios", "macos", "visionos"],
  "CarPlay": ["ios"],
  "MessageUI": ["ios"],
  "CoreNFC": ["ios"],
  "HealthKit": ["ios", "watchos", "visionos"],
  "HomeKit": ["ios", "tvos", "watchos", "visionos"],
  "WidgetKit": ["ios", "macos", "watchos", "visionos"],
]

/// An unanswerable `#if` condition. `evaluateIfConfigDecl(_:in:)` converts the thrown error into
/// a diagnostic on the condition's node and treats the condition as unknown.
struct ScanConfigurationError: Error, CustomStringConvertible {
  let description: String

  init(_ description: String) {
    self.description = description
  }
}

/// Evaluates an `#if` / `#elseif` / `#else` declaration against `configuration` using three-valued
/// logic (true, false, unknown).
///
/// `SwiftIfConfig`'s default evaluation collapses thrown errors to `false`, which inverts `!unknown`
/// to `true`, falls through to `#elseif`/`#else` after an unanswerable condition, and fails to
/// short-circuit `knownTrue || unknown` when the left-hand side is an `os(...)` check. Evaluating
/// `!`, `&&`, and `||` with Kleene three-valued logic avoids all three issues:
/// - `!unknown` stays `unknown`.
/// - `true || unknown` and `unknown || true` evaluate to `true` without warnings; `false && unknown`
///   and `unknown && false` evaluate to `false` without warnings.
/// - Once a clause evaluates to `unknown`, evaluation stops and returns `nil` so no subsequent
///   `#elseif` or `#else` clause activates.
func evaluateIfConfigDecl(
  _ node: IfConfigDeclSyntax,
  in configuration: ScanBuildConfiguration
) -> (clause: IfConfigClauseSyntax?, diagnostics: [Diagnostic]) {
  var diagnostics: [Diagnostic] = []
  for clause in node.clauses {
    if clause.poundKeyword.tokenKind == .poundElse {
      return (clause, diagnostics)
    }
    guard let condition = clause.condition else {
      return (nil, diagnostics)
    }
    let (value, clauseDiagnostics) = evaluateCondition(condition, in: configuration)
    diagnostics.append(contentsOf: clauseDiagnostics)
    switch value {
    case .known(true):
      return (clause, diagnostics)
    case .known(false):
      continue
    case .unknown:
      return (nil, diagnostics)
    }
  }
  return (nil, diagnostics)
}

private enum ConditionValue: Equatable {
  case known(Bool)
  case unknown
}

/// Evaluates an `#if` condition expression with three-valued logic, delegating leaf checks to
/// `SwiftIfConfig`.
private func evaluateCondition(
  _ expr: ExprSyntax,
  in configuration: ScanBuildConfiguration
) -> (value: ConditionValue, diagnostics: [Diagnostic]) {
  if let tuple = expr.as(TupleExprSyntax.self),
    tuple.elements.count == 1,
    let element = tuple.elements.first,
    element.label == nil
  {
    return evaluateCondition(element.expression, in: configuration)
  }
  if let prefix = expr.as(PrefixOperatorExprSyntax.self),
    prefix.operator.text == "!"
  {
    let (inner, diagnostics) = evaluateCondition(prefix.expression, in: configuration)
    switch inner {
    case .known(let flag):
      return (.known(!flag), diagnostics)
    case .unknown:
      return (.unknown, diagnostics)
    }
  }
  if let infix = expr.as(InfixOperatorExprSyntax.self),
    let op = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text
  {
    if op == "&&" {
      return evaluateConjunction([infix.leftOperand, infix.rightOperand], in: configuration)
    }
    if op == "||" {
      return evaluateDisjunction([[infix.leftOperand], [infix.rightOperand]], in: configuration)
    }
  }
  if let sequence = expr.as(SequenceExprSyntax.self) {
    let elements = Array(sequence.elements)
    if elements.count >= 3, elements.count.isMultiple(of: 2) == false {
      // Split into OR-separated groups of AND-separated factors (`&&` binds tighter than `||`).
      var orGroups: [[ExprSyntax]] = [[elements[0]]]
      var allLogical = true
      var index = 1
      while index < elements.count {
        guard let op = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text,
          op == "&&" || op == "||"
        else {
          allLogical = false
          break
        }
        let rhs = elements[index + 1]
        if op == "&&" {
          orGroups[orGroups.count - 1].append(rhs)
        } else {
          orGroups.append([rhs])
        }
        index += 2
      }
      if allLogical {
        return evaluateDisjunction(orGroups, in: configuration)
      }
    }
  }
  return evaluateLeafCondition(expr, in: configuration)
}

private func evaluateConjunction(
  _ factors: [ExprSyntax],
  in configuration: ScanBuildConfiguration
) -> (value: ConditionValue, diagnostics: [Diagnostic]) {
  var hasUnknown = false
  var diagnostics: [Diagnostic] = []
  for factor in factors {
    let (value, factorDiagnostics) = evaluateCondition(factor, in: configuration)
    switch value {
    case .known(false):
      return (.known(false), [])
    case .known(true):
      diagnostics.append(contentsOf: factorDiagnostics)
    case .unknown:
      hasUnknown = true
      diagnostics.append(contentsOf: factorDiagnostics)
    }
  }
  return (hasUnknown ? .unknown : .known(true), diagnostics)
}

private func evaluateDisjunction(
  _ groups: [[ExprSyntax]],
  in configuration: ScanBuildConfiguration
) -> (value: ConditionValue, diagnostics: [Diagnostic]) {
  var hasUnknown = false
  var diagnostics: [Diagnostic] = []
  for group in groups {
    let (value, groupDiagnostics) = evaluateConjunction(group, in: configuration)
    switch value {
    case .known(true):
      return (.known(true), [])
    case .known(false):
      diagnostics.append(contentsOf: groupDiagnostics)
    case .unknown:
      hasUnknown = true
      diagnostics.append(contentsOf: groupDiagnostics)
    }
  }
  return (hasUnknown ? .unknown : .known(false), diagnostics)
}

private func evaluateLeafCondition(
  _ expr: ExprSyntax,
  in configuration: ScanBuildConfiguration
) -> (value: ConditionValue, diagnostics: [Diagnostic]) {
  let probe = IfConfigDeclSyntax(
    clauses: IfConfigClauseListSyntax([
      IfConfigClauseSyntax(
        poundKeyword: .poundIfToken(),
        condition: expr.detached,
        elements: .statements([])
      )
    ])
  )
  let (active, rawDiagnostics) = probe.activeClause(in: configuration)
  let diagnostics = rawDiagnostics.map { diagnostic in
    Diagnostic(node: Syntax(expr), message: diagnostic.diagMessage)
  }
  if diagnostics.contains(where: { $0.diagMessage.severity == .error }) {
    return (.unknown, diagnostics)
  }
  return (.known(active != nil), diagnostics)
}
