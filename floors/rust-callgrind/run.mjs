#!/usr/bin/env node
// Runs Linux Rust iai-callgrind instruction-count benchmarks and converts output to unified JSON + Markdown.
import { spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "../..");
const outDir = resolve(here, process.argv.find((a) => a.startsWith("--out-dir="))?.slice(10) ?? "results");
mkdirSync(outDir, { recursive: true });

const MAP = {
  call_rust_noinline: "call.sync-add@rust-callgrind/rust-noinline",
  call_fn_ptr_indirect: "call.sync-add@rust-callgrind/fn-ptr-indirect",
  service_direct_noinline: "service.lookup@rust-callgrind/direct-noinline-ref",
  service_oncelock_dyn: "service.lookup@rust-callgrind/oncelock-dyn",
  service_atomic_ptr_acquire: "load.module-lookup@rust-callgrind/atomic-ptr-acquire",
  service_atomic_ptr_relaxed: "load.module-lookup@rust-callgrind/atomic-ptr-relaxed",
  error_result_ok_code: "error.rust-result@rust-callgrind/ok-code",
  error_result_err_code: "error.rust-result@rust-callgrind/err-code",
  error_result_err_string: "error.rust-result@rust-callgrind/err-string",
  buffer_field_volatile: "buffer.field-rust@rust-callgrind/volatile",
  record_scalar_flat: "record.scalar@rust-callgrind/flat-encode-decode",
  record_mixed_flat: "record.round-trip@rust-callgrind/flat-encode-decode",
  record_list_100_flat: "record.list-100@rust-callgrind/flat-encode-decode",
  string_utf8_to_utf16_ascii_1k: "string.utf8-to-utf16@rust-callgrind/ascii-1k",
  string_utf8_to_utf16_nonascii_1k: "string.utf8-to-utf16@rust-callgrind/nonascii-1k",
};

function cmdLine(cmd, argv) {
  const r = spawnSync(cmd, argv, { encoding: "utf8" });
  return r.status === 0 ? r.stdout.trim() : "";
}

const r = spawnSync("cargo", ["bench", "--bench", "rust_floors"], {
  cwd: here,
  encoding: "utf8",
  maxBuffer: 32 << 20,
});
process.stderr.write(r.stderr);
process.stdout.write(r.stdout);
if (r.status !== 0) process.exit(r.status ?? 1);

const cases = [];
let currentFn = null;
for (const raw of r.stdout.split("\n")) {
  const line = raw.replace(/\x1b\[[0-9;]*m/g, "").trim();
  const hdr = line.match(/^rust_floors::rust_floors::([a-z0-9_]+)/);
  if (hdr) {
    currentFn = hdr[1];
    continue;
  }
  if (currentFn && line.startsWith("Instructions:")) {
    const m = line.match(/Instructions:\s+([0-9]+)/);
    if (m && MAP[currentFn]) {
      const id = MAP[currentFn];
      const ir = Number(m[1]);
      const [left, right] = id.split("@");
      const [area, operation] = left.split(".");
      const [platform, mechanism] = right.split("/");
      cases.push({
        id,
        area,
        operation,
        platform,
        mechanism,
        unit: "Ir",
        min: ir,
        median: ir,
        mean: ir,
        max: ir,
        spread: 0,
        instructions: ir,
      });
    }
    currentFn = null;
  }
}

const cpu = cmdLine("bash", ["-lc", "lscpu | awk -F: '/Model name/ {gsub(/^ +/,\"\",$2); print $2; exit}'"]);
const cpus = Number(cmdLine("nproc", []) || 0);
const valgrind = cmdLine("valgrind", ["--version"]);
const rustc = cmdLine("rustc", ["--version"]);

const trial = {
  schema: 1,
  suite: "rust-callgrind",
  platform: "rust-callgrind",
  library: "iai-callgrind 0.16.2 (Valgrind Callgrind deterministic instruction counts)",
  runner: {
    os: `${process.platform} (${cmdLine("uname", ["-r"])})`,
    arch: process.arch,
    cpu,
    cpus,
    runtime: `${rustc}; ${valgrind}`,
    note: "Deterministic CPU instruction counts (Ir), immune to VM host jitter",
  },
  timestamp: new Date().toISOString(),
  cases,
};

const trialPath = join(outDir, "rust-callgrind-trial-1.json");
writeFileSync(trialPath, JSON.stringify(trial, null, 2) + "\n");
const agg = spawnSync("node", [
  join(repoRoot, "floors/scripts/aggregate.mjs"),
  "merge",
  "--out", join(outDir, "rust-callgrind.json"),
  "--md", join(outDir, "rust-callgrind.md"),
  trialPath,
], { cwd: repoRoot, encoding: "utf8" });
if (agg.status !== 0) throw new Error(agg.stderr);
console.error(`Parsed ${cases.length} Callgrind cases -> ${join(outDir, "rust-callgrind.json")}`);
