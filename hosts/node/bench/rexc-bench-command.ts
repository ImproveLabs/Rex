import { defineCommand } from "citty-universal";
import { rexcBench, type BenchPath, type BenchRuntime } from "./rexc-bench.ts";

const allPaths: BenchPath[] = ["nodeswift", "node"];
const allRuntimes: BenchRuntime[] = ["bun", "node"];

export const rexcBenchCommand = defineCommand({
  meta: {
    name: "rexc-bench",
    description: "Benchmark a NodeSwift add-on against the same Swift library as a Rexc module, in Bun and Node",
  },
  args: {
    build: { type: "boolean", default: false, description: "Check the generated Rexc files and build both benchmark libraries in release mode first" },
    runs: { type: "string", default: "3", description: "Processes per path and runtime" },
    paths: { type: "string", default: allPaths.join(","), description: `Which paths: ${allPaths.join(", ")}` },
    runtimes: { type: "string", default: allRuntimes.join(","), description: `Which runtimes: ${allRuntimes.join(", ")}` },
    quick: { type: "boolean", default: false, description: "A tenth of the iterations, to check the harness" },
  },
  async run({ args }) {
    const paths = args.paths.split(",") as BenchPath[];
    const runtimes = args.runtimes.split(",") as BenchRuntime[];
    const runs = Number(args.runs);
    const unknown = [...paths.filter((p) => !allPaths.includes(p)), ...runtimes.filter((r) => !allRuntimes.includes(r))];
    if (unknown.length > 0 || !Number.isInteger(runs) || runs < 1) {
      console.error(`rexc-bench: unknown ${unknown.join(", ") || `--runs ${args.runs}`}`);
      process.exitCode = 2;
      return;
    }
    process.exitCode = await rexcBench({ build: args.build, runs, paths, runtimes, quick: args.quick });
  },
});
