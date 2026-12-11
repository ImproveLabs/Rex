private enum Subcommand: String {
  case scanPackages = "scan-packages"
  case scanExports = "scan-exports"
  case expand
  case fix
}

/// The parsed result of `ScannerCLI.parse(arguments:)`.
enum CLIAction: Equatable {
  case help
  case scanPackages(paths: [String], defines: [String], deprecatedAlias: Bool)
  case scanExports(paths: [String])
  case expand(ExpandOptions)
  case fix(FixOptions)
}

/// A CLI usage failure returned by `ScannerCLI.parse(arguments:)`.
/// `message` is `nil` when no arguments were passed at all (only the usage text is printed).
struct CLIUsageError: Error, Equatable {
  let message: String?
}

/// Command-line front end for the scanner: parses the subcommand and paths, then delegates to the
/// matching `Scanner` entry (which runs the scan and writes its JSON output). Lives in the library
/// so the macro plugin executable can dispatch into it: the compiler always launches that executable
/// without arguments and speaks the plugin protocol over stdin, so any argument means a scanner
/// invocation. Each path may be a `.swift` file or a directory (scanned recursively for `.swift`
/// files).
///
/// Subcommands:
///   scan-packages  <path>...   fast: top-level `@ExpoModule`, `@SharedObject`, `@JSClass` and `@ExpoView` classes, for
///                              autolinking
///   scan-exports   <path>...   deep: full JS-exported surface, for TS type generation
///   expand         <path>...   the code that the macros generate, and their diagnostics
///   fix            <path>...   applies the Fix-Its of the macro diagnostics to the files
public enum ScannerCLI {
  /// Runs the CLI for the given arguments (argv without the executable path) and returns the
  /// process exit code: `0` on success, `1` if encoding the report fails, `2` on a usage error.
  /// `expand` also returns `1` for an error diagnostic (see `Scanner.runExpand`), and `fix` when it
  /// can't write a file (see `Scanner.runFix`).
  ///
  /// `expander` expands the macros for `expand` and `fix`. The plugin executable passes it, because the
  /// macro implementations live there; without it, `expand` and `fix` are usage errors.
  public static func run(arguments: [String], expander: MacroExpander? = nil) -> Int32 {
    switch parse(arguments: arguments) {
    case .failure(let error):
      if let message = error.message {
        return usageError(message)
      }
      writeToStandardError(usageText)
      return 2

    case .success(.help):
      writeToStandardOutput(usageText)
      return 0

    case .success(.scanPackages(let paths, let defines, let deprecatedAlias)):
      if deprecatedAlias {
        // `scan-modules` is the former name of `scan-packages`, kept as a deprecated alias.
        writeToStandardError("warning: scan-modules is deprecated, use scan-packages\n")
      }
      return Scanner.runPackages(paths: paths, defines: defines)

    case .success(.scanExports(let paths)):
      return Scanner.runExports(paths: paths)

    case .success(.expand(let options)):
      guard let expander else {
        return usageError("expand is only available in the macro plugin executable")
      }
      return Scanner.runExpand(options: options, expander: expander)

    case .success(.fix(let options)):
      guard let expander else {
        return usageError("fix is only available in the macro plugin executable")
      }
      return Scanner.runFix(options: options, expander: expander)
    }
  }

  /// Parses CLI arguments into an action without executing side effects.
  static func parse(arguments: [String]) -> Result<CLIAction, CLIUsageError> {
    guard let rawSubcommand = arguments.first else {
      return .failure(CLIUsageError(message: nil))
    }
    if rawSubcommand == "-h" || rawSubcommand == "--help" {
      return .success(.help)
    }

    let deprecatedAlias = rawSubcommand == "scan-modules"
    guard let subcommand = Subcommand(rawValue: deprecatedAlias ? Subcommand.scanPackages.rawValue : rawSubcommand)
    else {
      return .failure(CLIUsageError(message: "unknown subcommand '\(rawSubcommand)'"))
    }

    var paths: [String] = []
    var platform: String?
    var defines: [String] = []
    var expandOptions = ExpandOptions()
    var dryRun = false
    var onlyErrors = false
    var parsingOptions = true

    var rest = arguments.dropFirst().makeIterator()
    while let argument = rest.next() {
      guard parsingOptions else {
        paths.append(argument)
        continue
      }
      switch argument {
      case "--":
        parsingOptions = false
      case "-h", "--help":
        return .success(.help)
      case "--platform":
        guard let value = rest.next() else {
          return .failure(CLIUsageError(message: "--platform requires a value"))
        }
        platform = value
      case "--define":
        guard let value = rest.next() else {
          return .failure(CLIUsageError(message: "--define requires a value"))
        }
        defines.append(value)
      case "--symbol":
        guard let value = rest.next() else {
          return .failure(CLIUsageError(message: "--symbol requires a value"))
        }
        expandOptions.symbols.append(value)
      case "--json":
        expandOptions.json = true
      case "--diagnostics-only":
        expandOptions.diagnosticsOnly = true
      case "--dry-run":
        dryRun = true
      case "--only-errors":
        onlyErrors = true
      case _ where argument.hasPrefix("-"):
        return .failure(CLIUsageError(message: "unknown option '\(argument)'"))
      default:
        paths.append(argument)
      }
    }

    // The scans print JSON in any case and have no symbols to filter.
    if subcommand != .expand && subcommand != .fix && !expandOptions.symbols.isEmpty {
      return .failure(CLIUsageError(message: "--symbol is an option of expand and fix"))
    }
    if subcommand != .expand && subcommand != .fix && expandOptions.json {
      return .failure(CLIUsageError(message: "--json is an option of expand and fix"))
    }
    if subcommand != .expand && expandOptions.diagnosticsOnly {
      return .failure(CLIUsageError(message: "--diagnostics-only is an option of expand"))
    }
    if subcommand != .fix && (dryRun || onlyErrors) {
      return .failure(CLIUsageError(message: "--dry-run and --only-errors are options of fix"))
    }

    switch subcommand {
    case .scanPackages:
      // scan-packages is platform-agnostic: each reported module carries the platforms that include
      // it, and the consumer filters. An option selecting one platform would silently drop data.
      guard platform == nil else {
        return .failure(
          CLIUsageError(
            message:
              "scan-packages does not take --platform; each module reports its 'platforms' and the consumer filters"
          )
        )
      }
      guard !paths.isEmpty else {
        return .failure(CLIUsageError(message: "scan-packages requires at least one path"))
      }
      return .success(.scanPackages(paths: paths, defines: defines, deprecatedAlias: deprecatedAlias))

    case .scanExports:
      // The exports surface visitor doesn't evaluate `#if` blocks yet, so accepting the options
      // here would silently do nothing.
      guard platform == nil, defines.isEmpty else {
        return .failure(CLIUsageError(message: "scan-exports does not support --platform or --define"))
      }
      guard !paths.isEmpty else {
        return .failure(CLIUsageError(message: "scan-exports requires at least one path"))
      }
      return .success(.scanExports(paths: paths))

    case .expand:
      guard platform == nil, defines.isEmpty else {
        return .failure(CLIUsageError(message: "expand does not support --platform or --define"))
      }
      guard !paths.isEmpty else {
        return .failure(CLIUsageError(message: "expand requires at least one path"))
      }
      expandOptions.paths = paths
      return .success(.expand(expandOptions))

    case .fix:
      guard platform == nil, defines.isEmpty else {
        return .failure(CLIUsageError(message: "fix does not support --platform or --define"))
      }
      guard !paths.isEmpty else {
        return .failure(CLIUsageError(message: "fix requires at least one path"))
      }
      return .success(
        .fix(
          FixOptions(
            paths: paths,
            symbols: expandOptions.symbols,
            dryRun: dryRun,
            onlyErrors: onlyErrors,
            json: expandOptions.json
          )
        )
      )
    }
  }
}

/// The invoked executable's basename, so the usage text matches however the tool was launched
/// (the `ExpoModulesMacros` shipped in the package, or a locally built `ExpoModulesMacrosTool`).
private var toolName: String {
  guard let path = CommandLine.arguments.first else {
    return "ExpoModulesMacros"
  }
  // Windows paths may use either separator.
  return String(path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? Substring(path))
}

private var usageText: String {
  """
  usage: \(toolName) <subcommand> [options] [--] <path> [<path> ...]

  subcommands:
    scan-packages  fast scan for top-level @ExpoModule, @SharedObject, @JSClass and @ExpoView types (autolinking)
    scan-exports   deep scan of the full JS-exported surface (type generation)
    expand         print the code that the macros generate in the given .swift files (and in the
                   files of the given directories that use a macro), and the macro diagnostics
                   on stderr; exits with 1 when there is an error
    fix            apply the Fix-Its of the macro diagnostics to the files that expand takes, in
                   place, and print each one; doesn't format the files

  options (scan-packages only):
    --define <flag>   treat a conditional compilation flag (e.g. DEBUG) as set when resolving
                      each module's 'platforms' list; repeatable

  options (expand and fix):
    --symbol <name>      expand only a type ('MyModule', 'MyModule.Options') or a member
                         ('MyModule.greet'), and use only its diagnostics; repeatable
    --json               print a JSON report instead of text; exits with 0 also when errors
                         remain or a file cannot be written

  options (expand only):
    --diagnostics-only   print only the diagnostics, followed by a summary

  options (fix only):
    --dry-run            print the Fix-Its without changing the files
    --only-errors        apply only the Fix-Its of errors, not those of warnings

  options:
    -h, --help        print this help and exit
    --                treat the following arguments as paths

  """
}

/// Reports a usage error on stderr, followed by the usage text, and returns the usage exit code.
private func usageError(_ message: String) -> Int32 {
  writeToStandardError("error: \(message)\n" + usageText)
  return 2
}
