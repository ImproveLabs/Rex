import Foundation
import Testing

@testable import ExpoModulesCLI

/// An error at line 1 with one Fix-It for each element of `fixIts`, with the given edits.
private func diagnostic(_ fixIts: [(message: String, edits: [ExpansionEdit])]) -> ExpansionDiagnostic {
  ExpansionDiagnostic(
    severity: .error,
    message: "broken",
    line: 1,
    column: 1,
    fixIts: fixIts.map(\.message),
    fixItEdits: fixIts.map(\.edits)
  )
}

/// An expander that reports, for each `(old, new)` in `replacements` whose `old` the source contains,
/// an error with a Fix-It that replaces its first occurrence with `new`.
private func replacingExpander(_ replacements: [(old: String, new: String)]) -> MacroExpander {
  MacroExpander(attributeNames: ["ExpoModule"]) { source, file, _ in
    let text = Array(source.utf8)
    let diagnostics = replacements.compactMap { old, new -> ExpansionDiagnostic? in
      let needle = Array(old.utf8)
      guard let offset = text.indices.first(where: { text[$0...].starts(with: needle) }) else {
        return nil
      }
      return diagnostic([("Replace '\(old)'", [ExpansionEdit(offset: offset, original: old, replacement: new)])])
    }
    return ExpandedFile(file: file, expansions: [Expansion(symbol: nil, source: "")], diagnostics: diagnostics)
  }
}

@Suite("fix")
struct FixCLITests {
  @Test
  func `Applies the edits of each Fix-It`() {
    let fixed = applyFixIts(
      to: "func load() -> Int",
      diagnostics: [
        diagnostic([("Mark the function 'async'", [ExpansionEdit(offset: 12, original: "", replacement: "async ")])]),
        diagnostic([("Rename", [ExpansionEdit(offset: 5, original: "load", replacement: "fetch")])]),
      ]
    )
    #expect(fixed.source == "func fetch() async -> Int")
    #expect(fixed.fixIts.map(\.message) == ["Mark the function 'async'", "Rename"])
    #expect(fixed.fixIts.allSatisfy { $0.skipReason == nil })
  }

  @Test
  func `Skips a Fix-It whose original text isn't in the file`() {
    let fixed = applyFixIts(
      to: "func load()",
      diagnostics: [
        diagnostic([("Rename", [ExpansionEdit(offset: 5, original: "save", replacement: "fetch")])]),
        diagnostic([("Out of range", [ExpansionEdit(offset: 100, original: "", replacement: "x")])]),
        diagnostic([("Not mapped", [])]),
      ]
    )
    #expect(fixed.source == "func load()")
    #expect(fixed.fixIts.map(\.skipReason) == Array(repeating: "its edits aren't in the file", count: 3))
  }

  @Test
  func `Skips a Fix-It that overlaps an earlier one, or inserts at the same offset`() {
    let fixed = applyFixIts(
      to: "func load()",
      diagnostics: [
        diagnostic([("First", [ExpansionEdit(offset: 5, original: "load", replacement: "fetch")])]),
        diagnostic([("Overlapping", [ExpansionEdit(offset: 7, original: "ad", replacement: "")])]),
        diagnostic([("Same offset", [ExpansionEdit(offset: 5, original: "", replacement: "x")])]),
        diagnostic([("After", [ExpansionEdit(offset: 9, original: "", replacement: "Data")])]),
      ]
    )
    #expect(fixed.source == "func fetchData()")
    #expect(fixed.fixIts.map(\.skipReason) == [nil, "it overlaps another Fix-It", "it overlaps another Fix-It", nil])
  }

  @Test
  func `Skips a diagnostic with more than one Fix-It, and leaves out one with the same edits as an earlier one`() {
    let rename = ExpansionEdit(offset: 5, original: "load", replacement: "fetch")
    let fixed = applyFixIts(
      to: "func load()",
      diagnostics: [
        diagnostic([("Rename", [rename]), ("Remove", [ExpansionEdit(offset: 5, original: "load", replacement: "")])]),
        diagnostic([("Rename", [rename])]),
        diagnostic([("Rename", [rename])]),
      ]
    )
    #expect(fixed.source == "func fetch()")
    #expect(
      fixed.fixIts.map(\.skipReason) == [
        "the diagnostic has 2 Fix-Its to choose from", "the diagnostic has 2 Fix-Its to choose from", nil,
      ]
    )
  }

  @Test
  func `Leaves out the Fix-Its of a diagnostic without edits, such as a syntax error`() {
    let syntaxError = ExpansionDiagnostic(
      severity: .error,
      message: "expected ')'",
      line: 1,
      column: 1,
      fixIts: ["insert ')'"]
    )
    let fixed = applyFixIts(to: "func load(", diagnostics: [syntaxError])
    #expect(fixed.source == "func load(")
    #expect(fixed.fixIts.isEmpty)
  }

  @Test
  func `Expands the file again until no Fix-It applies`() {
    // Each replacement makes the next one possible, as a macro that stops at its first error does.
    let expander = replacingExpander([("a", "b"), ("b", "c"), ("c", "d")])
    let source = "let x = \"a\""
    let first = expander.expand(source, "f.swift", [])
    let fixed = fixSource(source, expanded: first, symbols: [], expander: expander)
    #expect(fixed.source == "let x = \"d\"")
    #expect(fixed.applied.count == 3)
  }

  @Test
  func `Stops after the maximum number of passes`() {
    let expander = replacingExpander([("a", "aa")])
    let source = "a"
    let fixed = fixSource(source, expanded: expander.expand(source, "f.swift", []), symbols: [], expander: expander)
    #expect(fixed.source == String(repeating: "a", count: maxFixPasses + 1))
    #expect(fixed.applied.count == maxFixPasses)
    #expect(fixed.reachedPassLimit)
    #expect(
      renderSkippedFixIts(fixed, file: "f.swift")
        == "f.swift: warning: stopped after \(maxFixPasses) passes; run fix again for the Fix-Its left\n"
    )

    let once = replacingExpander([("a", "b")])
    #expect(!fixSource("a", expanded: once.expand("a", "f.swift", []), symbols: [], expander: once).reachedPassLimit)
  }

  @Test
  func `Doesn't warn when the last of the maximum number of passes applies the last Fix-It`() {
    // Doubles the first `a` until the source has one more `a` than there are passes.
    let replacing = replacingExpander([("a", "aa")])
    let expander = MacroExpander(attributeNames: []) { source, file, symbols in
      source.count <= maxFixPasses
        ? replacing.expand(source, file, symbols) : ExpandedFile(file: file, expansions: [], diagnostics: [])
    }
    let fixed = fixSource("a", expanded: expander.expand("a", "f.swift", []), symbols: [], expander: expander)
    #expect(fixed.applied.count == maxFixPasses)
    #expect(!fixed.reachedPassLimit)
  }

  @Test
  func `With onlyErrors, applies only the Fix-Its of errors`() {
    let warning = ExpansionDiagnostic(
      severity: .warning,
      message: "not public",
      line: 1,
      column: 1,
      fixIts: ["Make it public"],
      fixItEdits: [[ExpansionEdit(offset: 0, original: "", replacement: "public ")]]
    )
    let error = diagnostic([("Rename", [ExpansionEdit(offset: 5, original: "load", replacement: "fetch")])])
    let source = "func load()"
    // Reports the diagnostics only for the original source, so the next pass applies nothing.
    let expander = MacroExpander(attributeNames: []) { text, file, _ in
      ExpandedFile(file: file, expansions: [], diagnostics: text == source ? [warning, error] : [])
    }
    let expanded = expander.expand(source, "f.swift", [])

    let all = fixSource(source, expanded: expanded, symbols: [], expander: expander)
    #expect(all.source == "public func fetch()")
    let errors = fixSource(source, expanded: expanded, symbols: [], onlyErrors: true, expander: expander)
    #expect(errors.source == "func fetch()")
    #expect(errors.fixIts.map(\.message) == ["Rename"])
  }

  @Test
  func `Prints the applied Fix-Its, and a warning for each skipped one`() {
    let fixed = FixedSource(
      source: "",
      fixIts: [
        FixItReport(line: 3, column: 5, message: "Mark the function 'async'", skipReason: nil),
        FixItReport(line: 7, column: 1, message: "Rename", skipReason: "it overlaps another Fix-It"),
      ]
    )
    #expect(renderAppliedFixIts(fixed, file: "f.swift") == "f.swift:3:5: fix-it: Mark the function 'async'\n")
    #expect(
      renderSkippedFixIts(fixed, file: "f.swift")
        == "f.swift:7:1: warning: skipped fix-it 'Rename': it overlaps another Fix-It\n"
    )
  }

  @Test
  func `A file that can't be written exits with 1, and the other files are still fixed`() throws {
    try withFile("let x = \"a\"\n") { file in
      let other = URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("Other.swift").path
      try "let y = \"a\"\n".write(toFile: other, atomically: true, encoding: .utf8)
      let options = FixOptions(paths: [file, other])
      let status = Scanner.runFix(options: options, expander: replacingExpander([("a", "b")])) {
        source,
        path,
        original in
        guard path != file else {
          throw FixWriteError(description: "disk full")
        }
        return try writeFixedSource(source, toFile: path, original: original)
      }
      #expect(status == 1)
      let unchanged = try String(contentsOfFile: file, encoding: .utf8)
      #expect(unchanged == "let x = \"a\"\n")
      let fixed = try String(contentsOfFile: other, encoding: .utf8)
      #expect(fixed == "let y = \"b\"\n")
    }
  }

  @Test
  func `Doesn't write a file that changed after fix read it`() throws {
    try withFile("let x = \"a\"\n") { file in
      let original = try Data(contentsOf: URL(fileURLWithPath: file))
      try "let x = \"edited\"\n".write(toFile: file, atomically: true, encoding: .utf8)
      #expect(throws: FixWriteError.self) {
        try writeFixedSource("let x = \"b\"\n", toFile: file, original: original)
      }
      let contents = try String(contentsOfFile: file, encoding: .utf8)
      #expect(contents == "let x = \"edited\"\n")
    }
  }

  @Test
  func `Keeps the byte order mark, the line endings and the non-ASCII text of the file`() throws {
    try withFile("") { file in
      let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
      try Data(bom + Array("// Zürich 🌍\r\nlet x = \"a\"\r\n".utf8)).write(to: URL(fileURLWithPath: file))
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: replacingExpander([("a", "b")])) == 0)
      let written = try Data(contentsOf: URL(fileURLWithPath: file))
      #expect(Array(written) == bom + Array("// Zürich 🌍\r\nlet x = \"b\"\r\n".utf8))
    }
  }

  #if !os(Windows)
  // Creating a symbolic link on Windows needs a privilege that CI doesn't have, and Windows has no POSIX
  // permissions.
  @Test
  func `Writes through a symbolic link, which keeps pointing to the file`() throws {
    try withFile("let x = \"a\"\n") { file in
      let link = URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("Link.swift").path
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
      #expect(ScannerCLI.run(arguments: ["fix", link], expander: replacingExpander([("a", "b")])) == 0)
      let destination = try FileManager.default.destinationOfSymbolicLink(atPath: link)
      #expect(destination == file)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(fixed == "let x = \"b\"\n")
    }
  }

  @Test
  func `Writes a file in place, which keeps its permissions and its other hard links`() throws {
    try withFile("let x = \"a\"\n") { file in
      let fileManager = FileManager.default
      try fileManager.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file)
      let link = URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("Link.swift").path
      try fileManager.linkItem(atPath: file, toPath: link)
      let original = try Data(contentsOf: URL(fileURLWithPath: file))

      #expect(try writeFixedSource("let x = \"b\"\n", toFile: file, original: original))
      let linked = try String(contentsOfFile: link, encoding: .utf8)
      #expect(linked == "let x = \"b\"\n")
      let permissions = try fileManager.attributesOfItem(atPath: file)[.posixPermissions] as? Int
      #expect(permissions == 0o640)
      // The link already has the fixed contents, so it isn't written or counted again.
      #expect(try !writeFixedSource("let x = \"b\"\n", toFile: link, original: original))
    }
  }

  @Test(.disabled(if: getuid() == 0, "root can write a read-only file"))
  func `Doesn't write a read-only file, and reports it unchanged`() throws {
    try withFile("let x = \"a\"\n") { file in
      let fileManager = FileManager.default
      try fileManager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file)
      defer { try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) }
      let original = try Data(contentsOf: URL(fileURLWithPath: file))
      #expect {
        try writeFixedSource("let x = \"b\"\n", toFile: file, original: original)
      } throws: { error in
        "\(error)".hasSuffix("the file is unchanged")
      }
      let contents = try String(contentsOfFile: file, encoding: .utf8)
      #expect(contents == "let x = \"a\"\n")
    }
  }
  #endif

  @Test
  func `Equality and the JSON report leave out the Fix-It edits`() throws {
    let withEdits = diagnostic([("Rename", [ExpansionEdit(offset: 5, original: "load", replacement: "fetch")])])
    let decoded = try JSONDecoder().decode(ExpansionDiagnostic.self, from: JSONEncoder().encode(withEdits))
    #expect(decoded.fixItEdits.isEmpty)
    #expect(decoded == withEdits)
  }

  @Test
  func `--dry-run doesn't write the file, and fix does`() throws {
    try withFile("let x = \"a\"\n") { file in
      let expander = replacingExpander([("a", "b")])
      #expect(ScannerCLI.run(arguments: ["fix", "--dry-run", file], expander: expander) == 0)
      let unchanged = try String(contentsOfFile: file, encoding: .utf8)
      #expect(unchanged == "let x = \"a\"\n")
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(fixed == "let x = \"b\"\n")
    }
  }

  @Test(arguments: [
    ["fix"],
    ["fix", "--diagnostics-only", "File.swift"],
    ["fix", "--define", "DEBUG", "File.swift"],
    ["expand", "--dry-run", "File.swift"],
    ["expand", "--only-errors", "File.swift"],
    ["scan-packages", "--dry-run", "/tmp"],
    ["scan-exports", "--json", "/tmp"],
  ])
  func `Rejects the options that fix doesn't take, and the options of fix elsewhere`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments, expander: replacingExpander([])) == 2)
  }

  @Test
  func `fixFiles returns structured applied, skipped, remainingDiagnostics, and writeError`() throws {
    try withFile("let x = \"a\"\n") { file in
      let unfixable = ExpansionDiagnostic(
        id: "test-unfixable",
        severity: .error,
        message: "manual fix needed",
        line: 1,
        column: 1
      )
      let expander = MacroExpander(attributeNames: []) { source, path, _ in
        var diags: [ExpansionDiagnostic] = [unfixable]
        if let range = source.range(of: "a") {
          let offset = source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
          diags.insert(
            diagnostic([("Replace 'a'", [ExpansionEdit(offset: offset, original: "a", replacement: "b")])]),
            at: 0
          )
        }
        return ExpandedFile(file: path, expansions: [], diagnostics: diags)
      }

      // Dry run simulates applied Fix-Its and remaining diagnostics without writing the file.
      let dryResult = try fixFiles(
        options: FixOptions(paths: [file], dryRun: true, json: true),
        expander: expander
      ).get()
      #expect(dryResult.schemaVersion == fixSchemaVersion)
      #expect(dryResult.dryRun == true)
      let dryFile = try #require(dryResult.files.first)
      #expect(dryFile.written == false)
      #expect(dryFile.applied == [AppliedFixIt(line: 1, column: 1, message: "Replace 'a'")])
      #expect(dryFile.skipped.isEmpty)
      #expect(dryFile.remainingDiagnostics == [unfixable])
      #expect(dryFile.reachedPassLimit == false)
      #expect(dryFile.writeError == nil)
      #expect(try String(contentsOfFile: file, encoding: .utf8) == "let x = \"a\"\n")

      // Write failure reports `writeError`, `written == false`, empty `applied` and `skipped`,
      // `reachedPassLimit == false`, and original diagnostics.
      let failResult = try fixFiles(options: FixOptions(paths: [file], json: true), expander: expander) {
        _,
        _,
        _ in
        throw FixWriteError(description: "disk full")
      }.get()
      let failFile = try #require(failResult.files.first)
      #expect(failFile.written == false)
      #expect(failFile.applied.isEmpty)
      #expect(failFile.skipped.isEmpty)
      #expect(failFile.reachedPassLimit == false)
      #expect(failFile.writeError == "disk full")
      #expect(failFile.remainingDiagnostics.count == 2)

      // JSON CLI exits 0 even when write fails because the report carries `writeError`.
      // Run while `file` still contains `"a"` so the write closure is actually invoked.
      var writeAttempted = false
      let jsonStatus = Scanner.runFix(options: FixOptions(paths: [file], json: true), expander: expander) {
        _,
        _,
        _ in
        writeAttempted = true
        throw FixWriteError(description: "disk full")
      }
      #expect(writeAttempted)
      #expect(jsonStatus == 0)

      // Successful write sets `written == true` and updates the file on disk.
      let liveResult = try fixFiles(options: FixOptions(paths: [file], json: true), expander: expander).get()
      let liveFile = try #require(liveResult.files.first)
      #expect(liveFile.written == true)
      #expect(liveFile.applied == [AppliedFixIt(line: 1, column: 1, message: "Replace 'a'")])
      #expect(liveFile.remainingDiagnostics == [unfixable])
      #expect(try String(contentsOfFile: file, encoding: .utf8) == "let x = \"b\"\n")
    }
  }

  @Test
  func `Final pass probe keeps newly revealed skipped Fix-Its and write failures clear simulated state`() throws {
    // Pass 1..maxFixPasses increments a counter from 0 to 10; on state 10, only a diagnostic with
    // two alternative Fix-Its remains (skipped, not applied), so `reachedPassLimit` is false and
    // `skipped` must reflect the post-pass-10 source.
    let counterExpander = MacroExpander(attributeNames: []) { source, path, _ in
      let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let value = Int(trimmed) else {
        return ExpandedFile(file: path, expansions: [], diagnostics: [])
      }
      if value < maxFixPasses {
        let next = "\(value + 1)"
        let fix = diagnostic([
          ("Increment to \(next)", [ExpansionEdit(offset: 0, original: trimmed, replacement: next)])
        ])
        return ExpandedFile(file: path, expansions: [], diagnostics: [fix])
      }
      let alternatives = diagnostic([
        ("Choice A", [ExpansionEdit(offset: 0, original: trimmed, replacement: "A")]),
        ("Choice B", [ExpansionEdit(offset: 0, original: trimmed, replacement: "B")]),
      ])
      return ExpandedFile(file: path, expansions: [], diagnostics: [alternatives])
    }

    try withFile("0\n") { file in
      let dryResult = try fixFiles(
        options: FixOptions(paths: [file], dryRun: true, json: true),
        expander: counterExpander
      ).get()
      let dryFile = try #require(dryResult.files.first)
      #expect(dryFile.applied.count == maxFixPasses)
      #expect(dryFile.reachedPassLimit == false)
      #expect(dryFile.skipped.map(\.message) == ["Choice A", "Choice B"])
      #expect(dryFile.remainingDiagnostics.count == 1)

      // When writing fails, `skipped` and `reachedPassLimit` revert to match the unchanged file.
      let failResult = try fixFiles(options: FixOptions(paths: [file], json: true), expander: counterExpander) {
        _,
        _,
        _ in
        throw FixWriteError(description: "read-only")
      }.get()
      let failFile = try #require(failResult.files.first)
      #expect(failFile.written == false)
      #expect(failFile.applied.isEmpty)
      #expect(failFile.skipped.isEmpty)
      #expect(failFile.reachedPassLimit == false)
      #expect(failFile.writeError == "read-only")
    }
  }

  @Test
  func `fix without an expander is a usage error`() {
    #expect(ScannerCLI.run(arguments: ["fix", "File.swift"]) == 2)
  }

  @Test
  func `fix takes only existing .swift files and directories`() throws {
    try withFile("") { file in
      #expect(ScannerCLI.run(arguments: ["fix", file + ".txt"], expander: replacingExpander([])) == 2)
    }
  }

  @Test
  func `The summary counts the Fix-Its and the files`() {
    #expect(renderFixSummary(applied: 0, files: 0, dryRun: false) == "No Fix-Its to apply.\n")
    #expect(renderFixSummary(applied: 1, files: 1, dryRun: false) == "Applied 1 Fix-It in 1 file.\n")
    #expect(renderFixSummary(applied: 3, files: 2, dryRun: true) == "Would apply 3 Fix-Its in 2 files.\n")
    #expect(
      renderFixSummary(applied: 1, files: 1, failed: 2, dryRun: false)
        == "Applied 1 Fix-It in 1 file. Could not write 2 files.\n"
    )
    #expect(renderFixSummary(applied: 0, files: 0, failed: 1, dryRun: false) == "Could not write 1 file.\n")
  }

  @Test
  func `fixSource reuses the parsed tree on later passes when expandTree is provided`() {
    var treeCalls = 0
    var sourceCalls = 0
    let expander = MacroExpander(
      attributeNames: ["ExpoModule"],
      expand: { _, file, _ in
        sourceCalls += 1
        return ExpandedFile(file: file, expansions: [], diagnostics: [])
      },
      expandTree: { tree, file, _ in
        treeCalls += 1
        let text = tree.description
        let diagnostics: [ExpansionDiagnostic] =
          text == "let x = \"a\""
          ? [diagnostic([("Replace", [ExpansionEdit(offset: 9, original: "a", replacement: "b")])])]
          : []
        return ExpandedFile(file: file, expansions: [], diagnostics: diagnostics)
      }
    )
    let first = ExpandedFile(
      file: "f.swift",
      expansions: [],
      diagnostics: [diagnostic([("Replace", [ExpansionEdit(offset: 9, original: "a", replacement: "b")])])]
    )
    let fixed = fixSource("let x = \"a\"", expanded: first, symbols: [], expander: expander)
    #expect(fixed.source == "let x = \"b\"")
    #expect(treeCalls == 1)
    #expect(sourceCalls == 0)
  }

  private func withFile(_ contents: String, _ body: (_ file: String) throws -> Void) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "scanner-fix-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("MyModule.swift")
    try contents.write(to: file, atomically: true, encoding: .utf8)
    try body(file.path)
  }
}
