"""Check desktop wall-clock medians on the reference Mac after ./build.sh."""
import json
from pathlib import Path
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parent / "target" / "desktop"
# Stage 1 reference medians, in ns per call. The counter here is a module
# function, separate from the method measured on a wrapped Rust object.
REFERENCE = {
    "add": 56.3, "noop": 41.6, "ascii20": 178.8, "ascii2000": 1390.0,
    "unicode": 260.1, "echo": 816.9, "sum1000": 9311.6, "rows100": 74829.1,
    "union": 419.1, "options": 377.8, "counter": 40.5,
}
LIMIT = {name: ns * 1.1 for name, ns in REFERENCE.items()}
LIMIT.update(object=744 / 5, ready=10301 / 5, listener=12621 / 5)


def run(bytecode, *args):
    output = subprocess.check_output([OUT / "rexc", OUT / bytecode, *args], text=True)
    return json.loads(output)["medians"]


def main():
    samples = []
    for _ in range(3):
        samples.append({**run("bench.hbc"), **run("lifetimes.hbc", "--async")})
    passed = True
    print("case          median ns       limit")
    for name, limit in LIMIT.items():
        ns = median(result[name] for result in samples)
        passed &= ns <= limit
        print(f"{name:12} {ns:10.1f}  {limit:10.1f}  {'ok' if ns <= limit else 'over'}")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
