#!/usr/bin/env node
'use strict';

// Static linter enforcing cross-platform Swift portability rules in `apple/Sources/`:
// 1. Every `import Foundation` must be inside an `#else` branch of
//    `#if canImport(FoundationEssentials)` (or `#if !canImport(FoundationEssentials)`).
// 2. Foundation-only APIs (`FileHandle`, `NSRegularExpression`, `CharacterSet`, `NSString`,
//    and `FileManager.enumerator` / `.enumerator(`) may not be used outside an Apple-only
//    `Foundation` fallback branch.
//
// Usage: node scripts/check-portability.js [path ...]

const childProcess = require('node:child_process');
const fs = require('node:fs');

const FORBIDDEN_APIS = [
  {
    name: 'FileHandle',
    pattern: /\bFileHandle\b/,
    hint: 'Use Core/StandardStreams.swift or Data/URL APIs from FoundationEssentials.',
  },
  {
    name: 'NSRegularExpression',
    pattern: /\bNSRegularExpression\b/,
    hint: 'Use Swift Regex or plain UTF-8 scanning instead of NSRegularExpression.',
  },
  {
    name: 'CharacterSet',
    pattern: /\bCharacterSet\b/,
    hint: 'Use Swift Character/UnicodeScalar predicates instead of CharacterSet.',
  },
  {
    name: 'NSString',
    pattern: /\bNSString\b/,
    hint: 'Use Swift String and URL APIs instead of NSString path methods.',
  },
  {
    name: 'FileManager.enumerator',
    pattern: /\.enumerator\s*\(/,
    hint: 'Guard FileManager.enumerator behind `#if canImport(FoundationEssentials) ... #else ... #endif`.',
  },
];

const IMPORT_FOUNDATION_PATTERN =
  /(?:^|;)\s*(?:@[A-Za-z_]\w*(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|package)\s+)?(?:@[A-Za-z_]\w*(?:\([^)]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?Foundation\b/;

/**
 * Strips `//` line comments, nested `/* ... *\/` block comments, and Swift string literal text
 * (single-line `"..."`, multiline `"""..."""`, and `#`-delimited raw strings) while preserving
 * newlines so line numbers stay unchanged, and keeping `\(...)` interpolation code intact.
 */
function stripCommentsAndStringsPreservingLines(source) {
  let i = 0;
  let out = '';

  function hasHashes(pos, count) {
    for (let k = 0; k < count; k += 1) {
      if (source[pos + k] !== '#') {
        return false;
      }
    }
    return true;
  }

  function scanString(hashCount, multiline) {
    // Emit a single space in place of literal text so adjacent tokens cannot merge.
    out += ' ';
    while (i < source.length) {
      if (multiline) {
        if (source.startsWith('"""', i) && source[i + 3] !== '"' && hasHashes(i + 3, hashCount)) {
          i += 3 + hashCount;
          return;
        }
      } else {
        if (source[i] === '"' && hasHashes(i + 1, hashCount)) {
          i += 1 + hashCount;
          return;
        }
        if (source[i] === '\n') {
          // Recover cleanly if a single-line string is unterminated.
          out += '\n';
          i += 1;
          return;
        }
      }

      if (source[i] === '\\' && hasHashes(i + 1, hashCount)) {
        const afterEscape = i + 1 + hashCount;
        if (source[afterEscape] === '(') {
          i = afterEscape + 1;
          out += '(';
          scanCode(true);
          out += ')';
          continue;
        }
        if (source[afterEscape] === '\r' && source[afterEscape + 1] === '\n') {
          out += '\n';
          i = afterEscape + 2;
          continue;
        }
        if (afterEscape < source.length) {
          if (source[afterEscape] === '\n') {
            out += '\n';
          }
          i = afterEscape + 1;
          continue;
        }
      }

      if (source[i] === '\n') {
        out += '\n';
      }
      i += 1;
    }
  }

  function scanCode(stopAtCloseParen) {
    let parenDepth = 0;
    while (i < source.length) {
      const ch = source[i];
      const next = source[i + 1];

      if (ch === '/' && next === '/') {
        i += 2;
        while (i < source.length && source[i] !== '\n' && source[i] !== '\r') {
          i += 1;
        }
        continue;
      }

      if (ch === '/' && next === '*') {
        // Emit a separating space so `import/*comment*/Foundation` doesn't merge adjacent tokens.
        out += ' ';
        let depth = 1;
        i += 2;
        while (i < source.length && depth > 0) {
          if (source[i] === '/' && source[i + 1] === '*') {
            depth += 1;
            i += 2;
          } else if (source[i] === '*' && source[i + 1] === '/') {
            depth -= 1;
            i += 2;
          } else {
            if (source[i] === '\n') {
              out += '\n';
            }
            i += 1;
          }
        }
        continue;
      }

      if (ch === '#') {
        let hashCount = 0;
        while (source[i + hashCount] === '#') {
          hashCount += 1;
        }
        if (source[i + hashCount] === '"') {
          const quotePos = i + hashCount;
          const multiline = source.startsWith('"""', quotePos);
          i = quotePos + (multiline ? 3 : 1);
          scanString(hashCount, multiline);
          continue;
        }
      }

      if (ch === '"') {
        const multiline = source.startsWith('"""', i);
        i += multiline ? 3 : 1;
        scanString(0, multiline);
        continue;
      }

      if (stopAtCloseParen) {
        if (ch === '(') {
          parenDepth += 1;
        } else if (ch === ')') {
          if (parenDepth === 0) {
            i += 1;
            return;
          }
          parenDepth -= 1;
        }
      }

      out += ch;
      i += 1;
    }
  }

  scanCode(false);
  return out;
}

function classifyFoundationCondition(condition) {
  if (/^canImport\s*\(\s*FoundationEssentials\s*\)$/.test(condition)) {
    return 'essentials';
  }
  if (/^!\s*canImport\s*\(\s*FoundationEssentials\s*\)$/.test(condition)) {
    return 'notEssentials';
  }
  return 'other';
}

/**
 * Checks a single Swift source string and returns an array of `{ file, line, message }` findings.
 */
function checkPortabilitySource(source, file) {
  const findings = [];
  const lines = stripCommentsAndStringsPreservingLines(source).split(/\r?\n/);
  // Each frame tracks whether an earlier branch in this `#if` chain already handled
  // `canImport(FoundationEssentials)` (`sawEssentials`) and whether the current branch only
  // compiles when `FoundationEssentials` is unavailable (`inFallback`).
  const stack = [];

  const inFoundationFallback = () => stack.some((frame) => frame.inFallback);

  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    const lineNumber = index + 1;
    const trimmed = line.trim();

    if (/^#if\b/.test(trimmed)) {
      const kind = classifyFoundationCondition(trimmed.slice(3).trim());
      stack.push({
        sawEssentials: kind === 'essentials',
        inFallback: kind === 'notEssentials',
      });
      continue;
    }
    if (/^#elseif\b/.test(trimmed)) {
      if (stack.length > 0) {
        const top = stack[stack.length - 1];
        if (top.sawEssentials) {
          top.inFallback = true;
        } else {
          const kind = classifyFoundationCondition(trimmed.slice(7).trim());
          if (kind === 'essentials') {
            top.sawEssentials = true;
            top.inFallback = false;
          } else {
            top.inFallback = kind === 'notEssentials';
          }
        }
      }
      continue;
    }
    if (/^#else\b/.test(trimmed)) {
      if (stack.length > 0) {
        const top = stack[stack.length - 1];
        top.inFallback = top.sawEssentials;
      }
      continue;
    }
    if (/^#endif\b/.test(trimmed)) {
      if (stack.length > 0) {
        stack.pop();
      }
      continue;
    }

    if (inFoundationFallback()) {
      continue;
    }

    if (IMPORT_FOUNDATION_PATTERN.test(line)) {
      findings.push({
        file,
        line: lineNumber,
        message:
          "unguarded 'import Foundation' breaks static Windows/Linux builds; guard with '#if canImport(FoundationEssentials) ... #else import Foundation #endif'",
      });
    }

    for (const api of FORBIDDEN_APIS) {
      if (api.pattern.test(line)) {
        findings.push({
          file,
          line: lineNumber,
          message: `Foundation-only API '${api.name}' is unavailable under FoundationEssentials. ${api.hint}`,
        });
      }
    }
  }

  return findings;
}

function listSwiftSources(paths) {
  const result = childProcess.spawnSync(
    'git',
    ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', ...paths],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 }
  );
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    throw new Error(`git ls-files exited with code ${result.status}:\n${result.stderr}`);
  }
  return [...new Set(result.stdout.split('\0'))].filter(
    (file) => file.endsWith('.swift') && fs.existsSync(file)
  );
}

function main() {
  const args = process.argv.slice(2);
  const paths = args.length > 0 ? args : ['apple/Sources'];
  const files = listSwiftSources(paths);
  let findingsCount = 0;

  for (const file of files) {
    const source = fs.readFileSync(file, 'utf8');
    const findings = checkPortabilitySource(source, file);
    for (const finding of findings) {
      console.error(`${finding.file}:${finding.line}: error: ${finding.message}`);
      findingsCount += 1;
    }
  }

  if (findingsCount > 0) {
    console.error(`Found ${findingsCount} FoundationEssentials portability issue${findingsCount === 1 ? '' : 's'}.`);
    return 1;
  }
  return 0;
}

module.exports = { checkPortabilitySource };

if (require.main === module) {
  try {
    process.exitCode = main();
  } catch (error) {
    console.error(error);
    process.exitCode = 1;
  }
}
