#!/usr/bin/env node
// Checks a revision of this repository, and every commit reachable from it, for text that must not be public:
// absolute home paths, device serials, tailnet host names, likely secrets, and any private terms you pass in a file
// kept outside the repository (one per line, matched case-insensitively; `#` starts a comment).
//
//   node scripts/audit.mjs [--ref HEAD] [--terms ../audit-terms.txt] [--allow 'README.md:SomeApp:1']
//
// `--allow path:term:count` permits up to `count` matches of a private term in one file at the revision (for
// example a single mention of a consumer in the README). Exits 1 when anything is found.
import { execFileSync, spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { createInterface } from "node:readline";

const args = process.argv.slice(2);
const option = (name, fallback) => {
  const at = args.indexOf(name);
  return at >= 0 ? args[at + 1] : fallback;
};
const options = (name) => args.flatMap((arg, at) => (arg === name ? [args[at + 1]] : []));
const ref = option("--ref", "HEAD");
const termsFile = option("--terms");
const allows = options("--allow").map((spec) => {
  const [path, term, count] = spec.split(":");
  return { path, term: term.toLowerCase(), count: Number(count ?? 1) };
});

const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const terms = termsFile
  ? readFileSync(termsFile, "utf8")
      .split("\n")
      .map((line) => line.replace(/#.*/, "").trim())
      .filter(Boolean)
  : [];

// Generic checks: each a name and a pattern.
const checks = [
  ["home path", /(?:\/Users|\/home)\/(?!runner\/|user\/|you\/|me\/|example\/|<)[A-Za-z0-9._-]+\//],
  ["tailnet name", /\b[a-z0-9-]+\.(?:tail[0-9a-f]{4,}\.)?ts\.net\b/i],
  ["adb serial", /\b(?:adb\s+-s|ANDROID_SERIAL=|--serial[ =])\s*(?!emulator-|\$|<|\{)[A-Za-z0-9.:]{8,}/],
  ["private key", /-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----/],
  ["AWS key", /\bAKIA[0-9A-Z]{16}\b/],
  ["GitHub token", /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}\b|\bgithub_pat_[A-Za-z0-9_]{40,}/],
  ["Slack token", /\bxox[abprs]-[A-Za-z0-9-]{10,}/],
  ["API key", /\b(?:sk-(?:ant-)?[A-Za-z0-9_-]{32,}|AIza[0-9A-Za-z_-]{35})\b/],
  ["secret assignment", /\b(?:password|passwd|secret|api[_-]?key|access[_-]?token)\s*[:=]\s*["'][^"'\s]{12,}["']/i],
  // A term matches as a whole word where it starts or ends with a word character ("Bex" does not match "rebex").
  ...terms.map((term) => [
    `term "${term}"`,
    new RegExp(`${/^\w/.test(term) ? "\\b" : ""}${escape(term)}${/\w$/.test(term) ? "\\b" : ""}`, "i"),
  ]),
];

let failures = 0;
const report = (where, name, line) => {
  failures += 1;
  console.log(`${where}: ${name}: ${line.trim().slice(0, 160)}`);
};

// 1. Every file at the revision.
const files = execFileSync("git", ["ls-tree", "-r", "-z", "--name-only", ref], { maxBuffer: 1 << 30 })
  .toString()
  .split("\0")
  .filter(Boolean);
let scanned = 0;
for (const path of files) {
  const blob = execFileSync("git", ["cat-file", "blob", `${ref}:${path}`], { maxBuffer: 1 << 30 });
  if (blob.includes(0)) continue; // binary
  scanned += 1;
  const seen = new Map();
  blob
    .toString()
    .split("\n")
    .forEach((line, index) => {
      for (const [name, pattern] of checks) {
        if (!pattern.test(line)) continue;
        const term = name.startsWith("term ") ? name.slice(6, -1).toLowerCase() : null;
        const allow = term && allows.find((a) => a.path === path && a.term === term);
        if (allow) {
          seen.set(term, (seen.get(term) ?? 0) + 1);
          if (seen.get(term) <= allow.count) continue;
        }
        report(`${ref}:${path}:${index + 1}`, name, line);
      }
    });
}
const atRevision = failures;

// 2. Every commit reachable from the revision: messages and added lines. Authorship is reported apart.
const commits = Number(execFileSync("git", ["rev-list", "--count", ref]).toString().trim());
const log = spawn("git", ["log", ref, "-p", "--no-color", "--no-ext-diff", "--format=@@commit %H%n%B"], {
  stdio: ["ignore", "pipe", "inherit"],
});
let commit = "";
const historyHits = new Map();
for await (const line of createInterface({ input: log.stdout, crlfDelay: Infinity })) {
  if (line.startsWith("@@commit ")) {
    commit = line.slice(9, 21);
    continue;
  }
  if (line.startsWith("+++") || line.startsWith("---") || line.startsWith("-") || line.startsWith(" ")) continue;
  if (line.startsWith("diff --git") || line.startsWith("index ") || line.startsWith("@@")) continue;
  for (const [name, pattern] of checks) {
    if (!pattern.test(line)) continue;
    const key = `${commit} ${name}`;
    if (historyHits.has(key)) continue;
    historyHits.set(key, line);
  }
}
for (const [key, line] of historyHits) report(`history ${key.split(" ")[0]}`, key.split(" ").slice(1).join(" "), line);

const authors = execFileSync("git", ["log", ref, "--format=%an <%ae>"]).toString().split("\n").filter(Boolean);
const counts = new Map();
for (const author of authors) counts.set(author, (counts.get(author) ?? 0) + 1);
const authorHits = [...counts].filter(([author]) => checks.some(([, pattern]) => pattern.test(author)));

console.log(
  `\naudit of ${ref}: ${scanned} text files (${files.length - scanned} binary skipped), ${commits} commits; ` +
    `${checks.length} checks (${terms.length} private terms${termsFile ? "" : ": pass --terms to add them"}).`,
);
console.log(`at the revision: ${atRevision} finding(s); in history: ${historyHits.size} finding(s).`);
if (authorHits.length > 0) {
  console.log("commit authorship matching a check (metadata, not content):");
  for (const [author, count] of authorHits) console.log(`  ${count} commit(s): ${author}`);
}
process.exitCode = failures > 0 ? 1 : 0;
