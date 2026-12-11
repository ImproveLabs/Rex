import ExpoModulesMacrosCore
import SwiftParser
import SwiftSyntax

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The options of `expand`, parsed by `ScannerCLI`.
struct ExpandOptions: Equatable {
  var paths: [String] = []
  var symbols: [String] = []
  var json = false
  var diagnosticsOnly = false
}

extension Scanner {
  /// Runs `expand`: expands the macros in each file with `expander` and prints the result. A
  /// directory stands for the `.swift` files in it that use one of the macros.
  ///
  /// As text, the expanded source goes to stdout and the diagnostics go to stderr in the
  /// `<file>:<line>:<column>: <severity>: <message>` format of the compiler. The exit code is `1`
  /// when there is an error diagnostic. With `--json`, the report goes to stdout and the exit code
  /// is `0` also with error diagnostics, because the report holds them; `1` then means that encoding
  /// failed. An input that can't be expanded (a missing path, a file that isn't Swift, a symbol that
  /// no file declares) is a usage error, `2`.
  static func runExpand(options: ExpandOptions, expander: MacroExpander) -> Int32 {
    let result: ExpandResult
    switch expandFiles(options: options, expander: expander) {
    case .success(let expanded):
      result = expanded
    case .failure(let error):
      writeToStandardError("error: \(error.message)\n")
      return 2
    }

    if options.json {
      do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        writeToStandardOutput(String(decoding: data, as: UTF8.self) + "\n")
        return 0
      } catch {
        writeToStandardError("error: failed to encode results: \(error)\n")
        return 1
      }
    }

    writeToStandardOutput(renderExpansions(result.files))
    writeToStandardError(renderDiagnostics(result.files))
    if options.diagnosticsOnly {
      writeToStandardError(renderSummary(result.files))
    }
    let hasErrors = result.files.contains { $0.diagnostics.contains { $0.severity == .error } }
    return hasErrors ? 1 : 0
  }
}

/// An input that `expand` can't take.
struct ExpandInputError: Error, Equatable {
  let message: String
}

/// Reads the files of `options`, expands each with `expander`, and returns the report that `expand`
/// prints. Separate from `runExpand` so tests can drive it without stdout.
///
/// A file keeps its path as it was passed and is always expanded. A directory is walked like the
/// scans walk it (`swiftFiles(in:)`, which skips dependency, build, test and example directories),
/// and only the files that use one of the macros are expanded, with their absolute paths. A file that
/// a directory also contains is expanded once.
func expandFiles(options: ExpandOptions, expander: MacroExpander) -> Result<ExpandResult, ExpandInputError> {
  expandSources(options: options, expander: expander).map { expanded in
    let files = expanded.sources.map(\.expanded)
    return ExpandResult(
      schemaVersion: expandSchemaVersion,
      files: options.diagnosticsOnly
        ? files.map { ExpandedFile(file: $0.file, expansions: [], diagnostics: $0.diagnostics) }
        : files
    )
  }
}

/// One source file that `expandSources` read, parsed and expanded.
struct ExpandedSource {
  let source: String
  let contents: Data
  let tree: SourceFileSyntax
  let expanded: ExpandedFile
}

/// The expanded files of a run plus any skipped plain-class files parsed solely for `ExpandHints`.
struct ExpandedSources {
  let sources: [ExpandedSource]
  let hintTrees: [SourceFileSyntax]
}

/// The files of `options` with their sources, raw bytes and parsed trees, expanded with `expander`,
/// as `expandFiles` describes. `fix` uses it too, because it edits the sources and reuses the other
/// files' trees (plus skipped superclass hint trees) for cross-file `ExpandHints`.
func expandSources(
  options: ExpandOptions,
  expander: MacroExpander
) -> Result<ExpandedSources, ExpandInputError> {
  let prefilter = MacroPrefilter(
    attributeNames: expander.attributeNames,
    freestandingNames: expander.freestandingNames
  )
  var sources: [(file: String, source: String, contents: Data)] = []
  var classFiles: [String: [String]] = [:]
  var seen: Set<String> = []
  for path in options.paths {
    switch isDirectory(atPath: path) {
    case nil:
      return .failure(ExpandInputError(message: "no such file or directory '\(path)'"))
    case .some(true):
      for file in swiftFiles(in: [path]) where !seen.contains(fileIdentity(file)) {
        guard let (source, contents) = readSource(atPath: file) else {
          return .failure(ExpandInputError(message: "could not read '\(file)'"))
        }
        seen.insert(fileIdentity(file))
        if mightContainMacro(in: source, prefilter: prefilter) {
          sources.append((file, source, contents))
        } else {
          for name in declaredClassNames(in: source) {
            classFiles[name, default: []].append(file)
          }
        }
      }
    case .some(false):
      guard path.hasSuffix(".swift") else {
        return .failure(ExpandInputError(message: "expand takes .swift files and directories, but got '\(path)'"))
      }
      guard !seen.contains(fileIdentity(path)) else {
        continue
      }
      guard let (source, contents) = readSource(atPath: path) else {
        return .failure(ExpandInputError(message: "could not read '\(path)'"))
      }
      seen.insert(fileIdentity(path))
      sources.append((path, source, contents))
    }
  }

  let parsed = sources.map {
    (file: $0.file, source: $0.source, contents: $0.contents, tree: Parser.parse(source: $0.source))
  }
  let hintTrees = additionalHintTrees(for: parsed.map(\.tree), classFiles: classFiles)
  // `@JSClass` reads the classes of all the expanded files and any skipped plain-class superclasses.
  let hints = expandHints(in: parsed.map(\.tree) + hintTrees)
  let files = ExpandHints.$current.withValue(hints) {
    parsed.map {
      ExpandedSource(
        source: $0.source,
        contents: $0.contents,
        tree: $0.tree,
        expanded: expander.expand(source: $0.source, tree: $0.tree, file: $0.file, symbols: options.symbols)
      )
    }
  }

  let found = Set(files.flatMap { $0.expanded.expansions.compactMap(\.symbol) })
  if let missing = options.symbols.first(where: { !found.contains($0) }) {
    return .failure(
      ExpandInputError(
        message: "no declaration of '\(missing)' in the given files; name a type ('Module'), a nested "
          + "type ('Module.Options') or a member ('Module.method')"
      )
    )
  }

  return .success(ExpandedSources(sources: files, hintTrees: hintTrees))
}

/// Parses skipped files from `classFiles` that may declare an unresolved superclass of a `@JSClass`
/// class in `trees`, repeating until no new superclass file is found. These trees contribute only to
/// `ExpandHints` and are not included in the expanded output.
private func additionalHintTrees(
  for trees: [SourceFileSyntax],
  classFiles: [String: [String]]
) -> [SourceFileSyntax] {
  guard !classFiles.isEmpty else {
    return []
  }
  var hintTrees: [SourceFileSyntax] = []
  var visitedFiles: Set<String> = []
  while true {
    let missing = unresolvedSuperclassNames(in: trees + hintTrees)
    let files = Set(missing.flatMap { classFiles[$0] ?? [] }).subtracting(visitedFiles)
    guard !files.isEmpty else {
      return hintTrees
    }
    for file in files.sorted() {
      visitedFiles.insert(file)
      guard let (source, _) = readSource(atPath: file) else {
        continue
      }
      hintTrees.append(Parser.parse(source: source))
    }
  }
}

/// The expanded sources as text. A single expansion is printed as it is; more than one each get a
/// `// <file>` or `// <file>: <symbol>` header and are separated by an empty line.
func renderExpansions(_ files: [ExpandedFile]) -> String {
  let expansions = files.flatMap { file in file.expansions.map { (file: file.file, expansion: $0) } }
  if expansions.count == 1, let only = expansions.first {
    return withTrailingNewline(only.expansion.source)
  }
  return expansions.map { file, expansion in
    let header = expansion.symbol.map { "// \(file): \($0)" } ?? "// \(file)"
    return "\(header)\n\n" + withTrailingNewline(expansion.source)
  }
  .joined(separator: "\n")
}

/// The diagnostics in the compiler's format, one line each, followed by their notes and Fix-Its.
func renderDiagnostics(_ files: [ExpandedFile]) -> String {
  var text = ""
  for file in files {
    for diagnostic in file.diagnostics {
      text +=
        "\(file.file):\(diagnostic.line):\(diagnostic.column): \(diagnostic.severity.rawValue): \(diagnostic.message)\n"
      for note in diagnostic.notes {
        text += "\(file.file):\(note.line):\(note.column): note: \(note.message)\n"
      }
      for fixIt in diagnostic.fixIts {
        text += "\(file.file):\(diagnostic.line):\(diagnostic.column): note: fix-it: \(fixIt)\n"
      }
    }
  }
  return text
}

/// The summary line of `--diagnostics-only`, for example `1 error and 2 warnings in 3 files`.
func renderSummary(_ files: [ExpandedFile]) -> String {
  let diagnostics = files.flatMap(\.diagnostics)
  let errors = diagnostics.filter { $0.severity == .error }.count
  let warnings = diagnostics.filter { $0.severity == .warning }.count
  let checked = count(files.count, "file")
  if errors == 0 && warnings == 0 {
    return "No macro errors or warnings in \(checked).\n"
  }
  let parts = [errors > 0 ? count(errors, "error") : nil, warnings > 0 ? count(warnings, "warning") : nil]
  return "\(parts.compactMap { $0 }.joined(separator: " and ")) in \(checked).\n"
}

private func count(_ n: Int, _ noun: String) -> String {
  "\(n) \(noun)\(n == 1 ? "" : "s")"
}

private func withTrailingNewline(_ text: String) -> String {
  text.hasSuffix("\n") ? text : text + "\n"
}
