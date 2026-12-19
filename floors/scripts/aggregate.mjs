#!/usr/bin/env node
// Aggregates multi-trial floor benchmark JSON files into a single summary JSON,
// Markdown table (for $GITHUB_STEP_SUMMARY), and sorted case-id list.
//
// Modes:
//   node floors/scripts/aggregate.mjs merge --out <out.json> [--md <out.md>] <trial1.json> [trial2.json ...]
//   node floors/scripts/aggregate.mjs summary --out-md <summary.md> [--case-ids <case-ids.txt>] <suite1.json> [suite2.json ...]
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";

function parseCaseId(id) {
  // <area>.<operation>@<platform>[/<mechanism>]
  const at = id.indexOf("@");
  if (at < 0) return { area: "unknown", operation: id, platform: "unknown", mechanism: "" };
  const left = id.slice(0, at);
  const right = id.slice(at + 1);
  const dot = left.indexOf(".");
  const area = dot >= 0 ? left.slice(0, dot) : left;
  const operation = dot >= 0 ? left.slice(dot + 1) : "";
  const slash = right.indexOf("/");
  const platform = slash >= 0 ? right.slice(0, slash) : right;
  const mechanism = slash >= 0 ? right.slice(slash + 1) : "";
  return { area, operation, platform, mechanism };
}

function sorted(xs) {
  return [...xs].sort((a, b) => a - b);
}

function median(xs) {
  if (!xs.length) return null;
  const s = sorted(xs);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

function mad(xs) {
  if (xs.length < 2) return 0;
  const med = median(xs);
  return median(xs.map((x) => Math.abs(x - med)));
}

function fmtNum(x, unit) {
  if (x == null || !Number.isFinite(x)) return "—";
  if (unit === "ms" || unit === "ms/100k") return x >= 100 ? x.toFixed(1) : x >= 10 ? x.toFixed(2) : x.toFixed(3);
  if (unit === "Ir") return Math.round(x).toLocaleString("en-US");
  if (x >= 10000) return x.toFixed(0);
  if (x >= 100) return x.toFixed(1);
  return x.toFixed(2);
}

function fmtAlloc(allocs, bytes) {
  const parts = [];
  if (allocs != null && Number.isFinite(allocs)) parts.push(`${allocs < 0.01 ? "0" : allocs.toFixed(2)} allocs`);
  if (bytes != null && Number.isFinite(bytes)) parts.push(`${bytes < 0.5 ? "0" : bytes.toFixed(0)} B`);
  return parts.length ? parts.join(" / ") : "—";
}

function mergeTrials(files) {
  const trials = files.map((f) => JSON.parse(readFileSync(f, "utf8")));
  const first = trials[0];
  const byId = new Map();
  const order = [];
  for (const trial of trials) {
    for (const c of trial.cases ?? []) {
      if (!byId.has(c.id)) {
        byId.set(c.id, []);
        order.push(c.id);
      }
      byId.get(c.id).push(c);
    }
  }
  const cases = [];
  for (const id of order) {
    const entries = byId.get(id);
    const meta = parseCaseId(id);
    const unit = entries[0].unit ?? "ns/op";
    const mins = entries.map((e) => e.min).filter((v) => v != null && Number.isFinite(v));
    const meds = entries.map((e) => e.median).filter((v) => v != null && Number.isFinite(v));
    const spreads = entries.map((e) => e.spread).filter((v) => v != null && Number.isFinite(v));
    const allocs = entries.map((e) => e.allocs_per_op).filter((v) => v != null && Number.isFinite(v));
    const allocBytes = entries.map((e) => e.alloc_bytes_per_op).filter((v) => v != null && Number.isFinite(v));
    const instrs = entries.map((e) => e.instructions).filter((v) => v != null && Number.isFinite(v));

    const minVal = mins.length ? Math.min(...mins) : null;
    const medVal = median(meds);
    const medMin = meds.length ? Math.min(...meds) : null;
    const medMax = meds.length ? Math.max(...meds) : null;
    const trialSpreadPct = medVal && medVal > 0 && meds.length > 1 ? ((medMax - medMin) / medVal) * 100 : 0;
    const withinSpread = median(spreads);

    cases.push({
      id,
      area: entries[0].area ?? meta.area,
      operation: entries[0].operation ?? meta.operation,
      platform: entries[0].platform ?? meta.platform,
      mechanism: entries[0].mechanism ?? meta.mechanism,
      unit,
      trials: entries.length,
      min: minVal,
      median: medVal,
      trial_medians: meds,
      trial_mad: meds.length > 1 ? mad(meds) : withinSpread ?? 0,
      trial_spread_pct: Number(trialSpreadPct.toFixed(2)),
      within_trial_spread: withinSpread,
      allocs_per_op: median(allocs),
      alloc_bytes_per_op: median(allocBytes),
      instructions: median(instrs),
    });
  }

  // Stability per area (median and max trial-to-trial spread %)
  const byArea = new Map();
  for (const c of cases) {
    if (!byArea.has(c.area)) byArea.set(c.area, []);
    byArea.get(c.area).push(c.trial_spread_pct);
  }
  const stability = {};
  for (const [area, pcts] of byArea) {
    stability[area] = {
      cases: pcts.length,
      median_spread_pct: Number((median(pcts) ?? 0).toFixed(2)),
      max_spread_pct: Number(Math.max(...pcts, 0).toFixed(2)),
    };
  }

  return {
    schema: 1,
    suite: first.suite,
    platform: first.platform,
    library: first.library,
    runner: first.runner,
    trials: trials.length,
    timestamp: new Date().toISOString(),
    stability,
    cases,
  };
}

function renderSuiteMarkdown(agg) {
  const r = agg.runner ?? {};
  const lines = [];
  lines.push(`## ${agg.suite} (${agg.platform})`);
  lines.push("");
  lines.push(`- **Library**: ${agg.library}`);
  lines.push(`- **Runner**: ${r.os ?? "?"} / ${r.arch ?? "?"} — ${r.cpu ?? "?"} (${r.cpus ?? "?"} vCPU)${r.runtime ? `, ${r.runtime}` : ""}${r.note ? ` — ${r.note}` : ""}`);
  lines.push(`- **Trials**: ${agg.trials}`);
  lines.push("");

  if (agg.trials > 1 && Object.keys(agg.stability ?? {}).length) {
    lines.push("### Stability across trials (spread = (max − min) / median of trial medians)");
    lines.push("");
    lines.push("| Area | Cases | Median spread | Max spread |");
    lines.push("| --- | ---: | ---: | ---: |");
    for (const [area, s] of Object.entries(agg.stability)) {
      lines.push(`| ${area} | ${s.cases} | ${s.median_spread_pct.toFixed(1)}% | ${s.max_spread_pct.toFixed(1)}% |`);
    }
    lines.push("");
  }

  // Best mechanism (floor) per area.operation@platform
  const byOp = new Map();
  for (const c of agg.cases) {
    const key = `${c.area}.${c.operation}@${c.platform}`;
    if (!byOp.has(key)) byOp.set(key, []);
    byOp.get(key).push(c);
  }
  lines.push("### Floors (cheapest mechanism per operation)");
  lines.push("");
  lines.push("| Operation | Cheapest mechanism | Min | Median | Spread | Allocs / op |");
  lines.push("| --- | --- | ---: | ---: | ---: | ---: |");
  for (const [key, list] of byOp) {
    const valid = list.filter((c) => c.median != null && Number.isFinite(c.median));
    if (!valid.length) continue;
    valid.sort((a, b) => a.median - b.median);
    const best = valid[0];
    const spreadStr = agg.trials > 1 ? `${best.trial_spread_pct.toFixed(1)}%` : best.within_trial_spread != null ? `${fmtNum(best.within_trial_spread, best.unit)}` : "—";
    lines.push(
      `| \`${key}\` | \`${best.mechanism || "—"}\` | ${fmtNum(best.min, best.unit)} ${best.unit} | ${fmtNum(best.median, best.unit)} ${best.unit} | ${spreadStr} | ${fmtAlloc(best.allocs_per_op, best.alloc_bytes_per_op)} |`,
    );
  }
  lines.push("");

  lines.push("<details><summary>All cases (" + agg.cases.length + ")</summary>");
  lines.push("");
  lines.push("| Case ID | Min | Median | Spread | Allocs / op | Instructions |");
  lines.push("| --- | ---: | ---: | ---: | ---: | ---: |");
  for (const c of agg.cases) {
    const spreadStr = agg.trials > 1 ? `${c.trial_spread_pct.toFixed(1)}%` : c.within_trial_spread != null ? `${fmtNum(c.within_trial_spread, c.unit)}` : "—";
    const instrStr = c.instructions != null ? Math.round(c.instructions).toLocaleString("en-US") : "—";
    lines.push(
      `| \`${c.id}\` | ${fmtNum(c.min, c.unit)} ${c.unit} | ${fmtNum(c.median, c.unit)} ${c.unit} | ${spreadStr} | ${fmtAlloc(c.allocs_per_op, c.alloc_bytes_per_op)} | ${instrStr} |`,
    );
  }
  lines.push("");
  lines.push("</details>");
  lines.push("");
  return lines.join("\n");
}

function main() {
  const args = process.argv.slice(2);
  const mode = args[0];
  if (mode === "merge") {
    let out = null;
    let md = null;
    const files = [];
    for (let i = 1; i < args.length; i++) {
      if (args[i] === "--out") out = args[++i];
      else if (args[i] === "--md") md = args[++i];
      else files.push(args[i]);
    }
    if (!files.length) throw new Error("merge requires at least one trial JSON file");
    const agg = mergeTrials(files);
    if (out) {
      mkdirSync(dirname(out), { recursive: true });
      writeFileSync(out, JSON.stringify(agg, null, 2) + "\n");
    } else {
      process.stdout.write(JSON.stringify(agg, null, 2) + "\n");
    }
    if (md) {
      mkdirSync(dirname(md), { recursive: true });
      writeFileSync(md, renderSuiteMarkdown(agg));
    }
  } else if (mode === "summary") {
    let outMd = null;
    let caseIdsOut = null;
    const files = [];
    for (let i = 1; i < args.length; i++) {
      if (args[i] === "--out-md") outMd = args[++i];
      else if (args[i] === "--case-ids") caseIdsOut = args[++i];
      else files.push(args[i]);
    }
    const suites = files.map((f) => JSON.parse(readFileSync(f, "utf8")));
    const md = ["# Rexc Floor Benchmarks Summary", "", ...suites.map(renderSuiteMarkdown)].join("\n");
    if (outMd) {
      mkdirSync(dirname(outMd), { recursive: true });
      writeFileSync(outMd, md);
    } else {
      process.stdout.write(md);
    }
    if (caseIdsOut) {
      const ids = [...new Set(suites.flatMap((s) => (s.cases ?? []).map((c) => c.id)))].sort();
      mkdirSync(dirname(caseIdsOut), { recursive: true });
      writeFileSync(caseIdsOut, ids.join("\n") + "\n");
    }
  } else {
    console.error("Usage: aggregate.mjs merge --out <out.json> [--md <out.md>] <trial.json...>");
    console.error("       aggregate.mjs summary --out-md <summary.md> [--case-ids <case-ids.txt>] <suite.json...>");
    process.exit(2);
  }
}

main();
