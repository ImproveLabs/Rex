import Foundation
import RexMacrosCore
import SwiftParser
import SwiftSyntax

// rex-apple-scan <path>... [--output <file>]
//
// Writes the Rex manifest of the `@RexModule` classes, `@RexRecord` structs, `RexEnum` and `@RexUnion` enums in
// the given Swift files and directories: Expo's scan-exports JSON with Rex's `rex` blocks (ScanExports.swift), the
// input of Rust's code generator (`rex-codegen`) and of the Node typings (`rex-node-types`).
// It reads the model with the same code as the macros (`RexModelReader`), so the order of the
// vtable entries and the signature strings are the macro's own.

var paths: [String] = []
var output: String?
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
  if argument == "--output" {
    output = arguments.popFirst()
  } else {
    paths.append(argument)
  }
}
guard !paths.isEmpty else {
  FileHandle.standardError.write(Data("usage: rex-apple-scan <path>... [--output <file>]\n".utf8))
  exit(2)
}

var files: [String] = []
for path in paths {
  var isDirectory: ObjCBool = false
  guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
    FileHandle.standardError.write(Data("rex-apple-scan: no such file: \(path)\n".utf8))
    exit(1)
  }
  if isDirectory.boolValue {
    let enumerator = FileManager.default.enumerator(atPath: path)
    while let relative = enumerator?.nextObject() as? String {
      if relative.hasSuffix(".swift") && !relative.contains(".build/") {
        files.append((path as NSString).appendingPathComponent(relative))
      }
    }
  } else {
    files.append(path)
  }
}
files.sort()

var manifest = RexManifest()
var failed = false
// The source file of each module, record and enum, for the manifest's `file`.
var declaredIn: [String: String] = [:]
for file in files {
  let source = try String(contentsOfFile: file, encoding: .utf8)
  guard source.contains("@RexModule") || source.contains("@RexRecord") || source.contains("RexEnum") || source.contains("@RexUnion")
  else {
    continue
  }
  let tree = Parser.parse(source: source)
  for statement in tree.statements {
    guard let decl = statement.item.as(DeclSyntax.self) else { continue }
    if let classDecl = decl.as(ClassDeclSyntax.self), let attribute = rexModuleAttribute(classDecl) {
      var reader = RexModelReader()
      manifest.modules.append(reader.module(classDecl, nameArgument: moduleNameArgument(attribute)))
      declaredIn[classDecl.name.text] = (file as NSString).lastPathComponent
      if !reader.issues.isEmpty {
        FileHandle.standardError.write(Data("rex-apple-scan: \(file): \(classDecl.name.text) has members Rust can't call; build it to see the diagnostics\n".utf8))
        failed = true
      }
    } else if let structDecl = decl.as(StructDeclSyntax.self),
      structDecl.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "RexRecord" })
    {
      for field in untypedRecordFields(structDecl) {
        FileHandle.standardError.write(Data("rex-apple-scan: \(file): \(untypedRecordFieldMessage(field.name, record: structDecl.name.text))\n".utf8))
        failed = true
      }
      manifest.records.append(recordModel(structDecl))
      declaredIn[structDecl.name.text] = (file as NSString).lastPathComponent
    } else if let enumDecl = decl.as(EnumDeclSyntax.self), isRexUnion(enumDecl) {
      let (model, issues) = unionModel(enumDecl)
      for issue in issues {
        FileHandle.standardError.write(Data("rex-apple-scan: \(file): \(issue.message)\n".utf8))
        failed = true
      }
      manifest.unions.append(model)
      declaredIn[model.name] = (file as NSString).lastPathComponent
    } else if let enumDecl = decl.as(EnumDeclSyntax.self), let model = enumModel(enumDecl) {
      manifest.enums.append(model)
      declaredIn[model.name] = (file as NSString).lastPathComponent
    }
  }
}

// The signature that Rust checks at bind includes the layouts of the records, enums and unions, which only the whole
// manifest knows (the vtable gets them from the types' `_rexLayout`).
for index in manifest.modules.indices {
  manifest.modules[index].signature = fullSignature(
    of: manifest.modules[index],
    records: manifest.records,
    enums: manifest.enums,
    unions: manifest.unions
  )
}

// Every type of the manifest has its own name: Rust generates one type per name. That includes the record a union case
// with two or more values carries, named after the case.
var typeNames: [String: String] = [:]
let declared = manifest.records.map { ($0.name, "the record \($0.name)") } + manifest.enums.map { ($0.name, "the enum \($0.name)") }
  + manifest.unions.map { ($0.name, "the union \($0.name)") }
  + manifest.unions.flatMap { union in
    union.cases.compactMap { unionCase in unionCase.recordName.map { ($0, "the record of \(union.name).\(unionCase.name)") } }
  }
for (name, what) in declared {
  if let other = typeNames[name] {
    FileHandle.standardError.write(Data("rex-apple-scan: \(what) and \(other) are both named \(name): Rust needs one type per name; rename one\n".utf8))
    failed = true
  }
  typeNames[name] = what
}

let document: JSON
do {
  document = try ScanExportsWriter(manifest).document(manifest, files: declaredIn)
} catch {
  FileHandle.standardError.write(Data("rex-apple-scan: \(error)\n".utf8))
  exit(1)
}
let data = Data((document.render() + "\n").utf8)
if let output {
  try data.write(to: URL(fileURLWithPath: output))
} else {
  FileHandle.standardOutput.write(data)
}
exit(failed ? 1 : 0)

func rexModuleAttribute(_ classDecl: ClassDeclSyntax) -> AttributeSyntax? {
  for element in classDecl.attributes {
    if let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "RexModule" {
      return attribute
    }
  }
  return nil
}

func moduleNameArgument(_ attribute: AttributeSyntax) -> String? {
  guard case .argumentList(let arguments) = attribute.arguments,
    let first = arguments.first, first.label == nil,
    let literal = first.expression.as(StringLiteralExprSyntax.self),
    let segment = literal.segments.first?.as(StringSegmentSyntax.self)
  else {
    return nil
  }
  return segment.content.text
}
