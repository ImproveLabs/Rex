#!/usr/bin/env python3
"""Merge results/{hotspot,emulator,quest3}.tsv into one markdown table per group: min/median ns and B/op."""
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
cols = [("HotSpot", "hotspot.tsv"), ("emulator", "emulator.tsv"), ("Quest 3", "quest3.tsv")]
data, order = {}, []
for name, f in cols:
    p = os.path.join(here, "results", f)
    if not os.path.exists(p):
        continue
    for line in open(p):
        if not line.startswith("R\t"):
            continue
        parts = line.rstrip("\n").split("\t")
        _, g, op, mech, mn, med, alloc, first, n = parts[:9]
        k = (g, op, mech)
        if k not in data:
            data[k] = {}
            order.append(k)
        data[k][name] = (float(mn), float(med), float(alloc))
present = [c for c, f in cols if os.path.exists(os.path.join(here, "results", f))]
group = None
for k in order:
    g, op, mech = k
    if g != group:
        group = g
        print(f"\n### {g}\n\n| op | mechanism | " + " | ".join(f"{c} min/med" for c in present) + " | B/op (" + "/".join(present) + ") |")
        print("|" + "---|" * (3 + len(present)))
    d = data[k]
    cells = [f"{d[c][0]:.1f} / {d[c][1]:.1f}" if c in d else "" for c in present]
    allocs = "/".join(f"{d[c][2]:.0f}" if c in d else "-" for c in present)
    print(f"| {op} | {mech} | " + " | ".join(cells) + f" | {allocs} |")
