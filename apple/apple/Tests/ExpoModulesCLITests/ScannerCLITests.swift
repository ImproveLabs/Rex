import Testing

@testable import ExpoModulesCLI

/// Covers the CLI's argument handling and exit codes. The scans it dispatches to are covered by
/// `ScanPackagesTests` and the visitor suites; success paths print JSON to stdout, so only the
/// non-printing paths are asserted here.
@Suite("Scanner CLI")
struct ScannerCLITests {
  @Test
  func `No arguments is a usage error`() {
    #expect(ScannerCLI.run(arguments: []) == 2)
  }

  @Test(arguments: [["-h"], ["--help"], ["scan-packages", "--help"]])
  func `Help requests exit successfully`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments) == 0)
  }

  @Test(arguments: [["scan-packages"], ["scan-exports"]])
  func `A subcommand without paths is a usage error`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments) == 2)
  }

  @Test
  func `An unknown subcommand is a usage error`() {
    #expect(ScannerCLI.run(arguments: ["scan-everything", "/tmp"]) == 2)
  }

  @Test(arguments: [["scan-packages", "--platform"], ["scan-packages", "/tmp", "--define"]])
  func `An option without its value is a usage error`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments) == 2)
  }

  @Test
  func `scan-packages rejects --platform`() {
    #expect(ScannerCLI.run(arguments: ["scan-packages", "--platform", "iOS", "/tmp"]) == 2)
  }

  @Test
  func `scan-exports rejects the scan-packages options`() {
    #expect(ScannerCLI.run(arguments: ["scan-exports", "--platform", "iOS", "/tmp"]) == 2)
    #expect(ScannerCLI.run(arguments: ["scan-exports", "--define", "DEBUG", "/tmp"]) == 2)
  }

  @Test(arguments: [
    ["scan-packages", "--unknown", "/tmp"],
    ["scan-packages", "-x", "/tmp"],
    ["scan-packages", "-", "/tmp"],
    ["scan-packages", "--define=DEBUG", "/tmp"],
    ["scan-exports", "--bogus", "/tmp"],
    ["expand", "--bogus", "File.swift"],
    ["fix", "--bogus", "File.swift"],
    ["scan-packages", "/tmp", "--trailing-flag"],
  ])
  func `Unknown options before -- are usage errors`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments) == 2)
    guard case .failure(let error) = ScannerCLI.parse(arguments: arguments) else {
      Issue.record("Expected usage error for \(arguments)")
      return
    }
    #expect(error.message?.hasPrefix("unknown option ") == true)
  }

  @Test
  func `Arguments after -- are treated as positional paths`() {
    #expect(
      ScannerCLI.parse(arguments: ["scan-packages", "--define", "DEBUG", "--", "--help", "-h", "--unknown", "--"])
        == .success(
          .scanPackages(paths: ["--help", "-h", "--unknown", "--"], defines: ["DEBUG"], deprecatedAlias: false)
        )
    )
    #expect(
      ScannerCLI.parse(arguments: ["scan-exports", "--", "-file.swift", "--define"])
        == .success(.scanExports(paths: ["-file.swift", "--define"]))
    )
    #expect(
      ScannerCLI.parse(arguments: ["expand", "--json", "--symbol", "MyModule", "--", "--help"])
        == .success(
          .expand(ExpandOptions(paths: ["--help"], symbols: ["MyModule"], json: true, diagnosticsOnly: false))
        )
    )
    #expect(
      ScannerCLI.parse(arguments: ["fix", "--dry-run", "--json", "--", "-h"])
        == .success(.fix(FixOptions(paths: ["-h"], symbols: [], dryRun: true, onlyErrors: false, json: true)))
    )
  }

  @Test(arguments: [
    ["scan-packages", "--"],
    ["scan-exports", "--"],
    ["expand", "--"],
    ["fix", "--"],
  ])
  func `-- with no following paths is a usage error`(arguments: [String]) {
    #expect(ScannerCLI.run(arguments: arguments) == 2)
  }

  @Test
  func `Help flags as option values or after -- do not trigger help`() {
    #expect(
      ScannerCLI.parse(arguments: ["scan-packages", "--define", "--help", "--define", "-h", "/tmp"])
        == .success(.scanPackages(paths: ["/tmp"], defines: ["--help", "-h"], deprecatedAlias: false))
    )
    #expect(
      ScannerCLI.parse(arguments: ["scan-packages", "--define", "--help"])
        == .failure(CLIUsageError(message: "scan-packages requires at least one path"))
    )
    #expect(
      ScannerCLI.parse(arguments: ["expand", "--symbol", "-h", "File.swift"])
        == .success(.expand(ExpandOptions(paths: ["File.swift"], symbols: ["-h"], json: false, diagnosticsOnly: false)))
    )
    #expect(
      ScannerCLI.parse(arguments: ["scan-packages", "--define", "--", "/tmp"])
        == .success(.scanPackages(paths: ["/tmp"], defines: ["--"], deprecatedAlias: false))
    )
    #expect(ScannerCLI.run(arguments: ["scan-modules", "--help"]) == 0)
    #expect(ScannerCLI.parse(arguments: ["scan-packages", "/tmp", "-h"]) == .success(.help))
  }
}
