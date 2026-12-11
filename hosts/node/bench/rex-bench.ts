import { spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Measurement } from "./worker.ts";

export type BenchPath = "nodeswift" | "node";
export type BenchRuntime = "bun" | "node";

export interface RexBenchOptions {
  build: boolean;
  runs: number;
  paths: BenchPath[];
  runtimes: BenchRuntime[];
  quick: boolean;
}

const here = import.meta.dirname;
const root = join(here, "..");

/** What each path is, for the table's column headings. */
export const pathNames: Record<BenchPath, string> = {
  nodeswift: "NodeSwift add-on",
  node: "Rex, generated Node half",
};

function run(command: string, args: string[], cwd: string): void {
  const result = spawnSync(command, args, { cwd, stdio: "inherit" });
  if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed in ${cwd}`);
}

const median = (values: number[]) => {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle]! : (sorted[middle - 1]! + sorted[middle]!) / 2;
};

const format = (value: number) => (value >= 100 ? value.toFixed(0) : value >= 10 ? value.toFixed(1) : value.toFixed(2));

export async function rexBench(options: RexBenchOptions): Promise<number> {
  const nodeswift = join(here, "nodeswift/.build/release/libBenchNodeSwift.dylib");
  const rex = join(here, "rex/.build/release/libBenchRex.dylib");
  const manifest = join(here, "rex/.build/release/BenchRex.rex.json");
  if (options.build) {
    // The flags NodeSwift's builder passes.
    const napi = 8;
    const nodeswiftFlags = [
      ...["-Xcc", `-DNAPI_VERSION=${napi}`, "-Xswiftc", "-DNAPI_VERSIONED"],
      ...Array.from({ length: napi }, (_, index) => ["-Xswiftc", `-DNAPI_GE_${index + 1}`]).flat(),
      ...["-Xlinker", "-undefined", "-Xlinker", "dynamic_lookup"],
    ];
    run("swift", ["build", "-c", "release", ...nodeswiftFlags], join(here, "nodeswift"));
    run("swift", ["build", "-c", "release"], join(here, "rex"));
    run("swift", ["build", "-c", "release", "--product", "rex-apple-scan"], join(here, "rex"));
    const scan = spawnSync(join(here, "rex/.build/release/rex-apple-scan"), [join(here, "rex/Sources/BenchRex")], { encoding: "utf8" });
    if (scan.status !== 0) throw new Error(scan.stderr);
    writeFileSync(manifest, scan.stdout);
  }
  const collected = new Map<string, Map<string, { unit: string; values: number[] }>>();
  const columns: string[] = [];
  for (const runtime of options.runtimes) {
    for (const path of options.paths) {
      const column = `${pathNames[path]} (${runtime === "bun" ? "Bun" : "Node"})`;
      columns.push(column);
      for (let index = 0; index < options.runs; index++) {
        const config = {
          path,
          nodeswift,
          rex,
          manifest,
          pump: join(here, "pump.ts"),
          quick: options.quick,
        };
        const command = runtime === "bun" ? process.execPath.includes("bun") ? process.execPath : "bun" : "node";
        const args = runtime === "bun" ? [join(here, "worker.ts")] : ["--expose-gc", join(here, "worker.ts")];
        const result = spawnSync(command, args, { encoding: "utf8", env: { ...process.env, REX_BENCH: JSON.stringify(config) } });
        const line = result.stdout.trim().split("\n").at(-1) ?? "";
        if (result.status !== 0 || !line.startsWith("{")) {
          console.error(`rex-bench: ${column} failed:\n${result.stderr}`);
          return 1;
        }
        const output = JSON.parse(line) as { runtime: string; results: Measurement[] };
        console.error(`rex-bench: ${column} run ${index + 1}/${options.runs} (${output.runtime})`);
        for (const measurement of output.results) {
          const row = collected.get(measurement.name) ?? new Map();
          collected.set(measurement.name, row);
          const cell = row.get(column) ?? { unit: measurement.unit, values: [] };
          cell.values.push(...measurement.batches);
          row.set(column, cell);
        }
      }
    }
  }
  const lines = [
    `| Measurement | ${columns.join(" | ")} |`,
    `|---|${columns.map(() => "---").join("|")}|`,
  ];
  for (const [name, row] of collected) {
    const unit = [...row.values()][0]?.unit ?? "";
    const cells = columns.map((column) => {
      const cell = row.get(column);
      if (!cell) return "n/a";
      const sorted = [...cell.values].sort((a, b) => a - b);
      return sorted.length === 1 ? format(sorted[0]!) : `${format(median(sorted))} (${format(sorted[0]!)}–${format(sorted.at(-1)!)})`;
    });
    lines.push(`| ${name} [${unit}] | ${cells.join(" | ")} |`);
  }
  const table = lines.join("\n");
  const results = join(here, "results");
  mkdirSync(results, { recursive: true });
  const stamp = new Date().toISOString().replace(/[:.]/g, "-");
  writeFileSync(join(results, `${stamp}.raw.json`), JSON.stringify(Object.fromEntries([...collected].map(([k, v]) => [k, Object.fromEntries(v)])), null, 1));
  writeFileSync(join(results, options.quick ? "quick.md" : "latest.md"), `Median of all batches (range), ${options.runs} process(es) per column.\n\n${table}\n`);
  console.log(table);
  return 0;
}
