'use strict';

const assert = require('node:assert/strict');
const { describe, it } = require('node:test');

const { checkPortabilitySource } = require('../scripts/check-portability');

describe('FoundationEssentials portability linter', () => {
  it('allows guarded Foundation imports and Apple-only fallbacks', () => {
    const source = `
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

#if canImport(FoundationEssentials)
func walk() {}
#else
func walk(fm: FileManager, url: URL) {
  _ = fm.enumerator(at: url, includingPropertiesForKeys: nil)
}
#endif
`;
    assert.deepEqual(checkPortabilitySource(source, 'Test.swift'), []);
  });

  it('allows !canImport(FoundationEssentials) blocks', () => {
    const source = `
#if !canImport(FoundationEssentials)
import Foundation
let set = CharacterSet.whitespaces
#endif
`;
    assert.deepEqual(checkPortabilitySource(source, 'Test.swift'), []);
  });

  it('ignores comments mentioning forbidden APIs', () => {
    const source = `
// Don't use FileHandle, NSRegularExpression, CharacterSet, NSString, or .enumerator(
/* Nested /* FileHandle */ NSString */
let ok = 1
`;
    assert.deepEqual(checkPortabilitySource(source, 'Test.swift'), []);
  });

  it('reports unguarded Foundation imports and Foundation-only APIs', () => {
    const source = `
import Foundation
let a = FileHandle.standardOutput
let b = try NSRegularExpression(pattern: "a")
let c = CharacterSet.alphanumerics
let d = ("x" as NSString).lastPathComponent
let e = FileManager.default.enumerator(atPath: ".")
`;
    const findings = checkPortabilitySource(source, 'Bad.swift');
    assert.equal(findings.length, 6);
    assert.deepEqual(
      findings.map((f) => f.line),
      [2, 3, 4, 5, 6, 7]
    );
  });

  it('reports forbidden APIs inside the FoundationEssentials branch of #if canImport(FoundationEssentials)', () => {
    const source = `
#if canImport(FoundationEssentials)
let handle = FileHandle.standardError
#else
let handle = FileHandle.standardError
#endif
`;
    const findings = checkPortabilitySource(source, 'Branch.swift');
    assert.equal(findings.length, 1);
    assert.equal(findings[0].line, 3);
  });

  it('handles #elseif branches cleanly for FoundationEssentials guards', () => {
    const valid = `
#if canImport(FoundationEssentials)
import FoundationEssentials
#elseif canImport(Foundation)
import Foundation
let a = FileHandle.standardOutput
#else
import Foundation
#endif

#if os(Linux)
let ok = 1
#elseif !canImport(FoundationEssentials)
import Foundation
let b = CharacterSet.whitespaces
#endif
`;
    assert.deepEqual(checkPortabilitySource(valid, 'ElseIf.swift'), []);

    const invalidElseAfterNotEssentials = `
#if os(Linux)
let ok = 1
#elseif !canImport(FoundationEssentials)
import Foundation
#else
import Foundation
#endif
`;
    const findings = checkPortabilitySource(invalidElseAfterNotEssentials, 'ElseIfBad.swift');
    assert.equal(findings.length, 1);
    assert.equal(findings[0].line, 7);
  });

  it('ignores comments and forbidden tokens inside string literals while checking interpolations', () => {
    const source = `
let commentStart = "/*"
let lineComment = "// FileHandle"
let raw = #"/* not a comment */ import Foundation"#
let multiline = """
#if os(iOS)
import Foundation
let x = FileHandle.standardOutput
"""
let trailingQuote = """hello""""
import Foundation
let interp = "prefix \\(FileHandle.standardOutput)"
let rawInterp = #"prefix \\#(NSString.self)"#
`;
    const findings = checkPortabilitySource(source, 'Strings.swift');
    assert.deepEqual(
      findings.map((f) => f.line),
      [11, 12, 13]
    );
  });

  it('reports attribute-qualified, declaration, and semicolon-separated Foundation imports', () => {
    const source = `
@preconcurrency import Foundation
@_implementationOnly import Foundation
@_exported public import Foundation
@_spi(Private) import Foundation
import class Foundation.FileHandle
import SwiftSyntax; import Foundation
import/*comment*/Foundation
return/*comment*/FileHandle.standardOutput
import FoundationEssentials
`;
    const findings = checkPortabilitySource(source, 'Imports.swift');
    // Line 6 hits both import Foundation and FileHandle; lines 2, 3, 4, 5, 7, 8 hit import Foundation;
    // line 9 hits FileHandle.
    assert.deepEqual(
      findings.map((f) => f.line),
      [2, 3, 4, 5, 6, 6, 7, 8, 9]
    );
  });
});
