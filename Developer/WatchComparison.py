"""Report paired, per-process Release measurements. Inputs contain no process names or paths."""

import json
from pathlib import Path
from statistics import median
import sys


def difference(rows, name):
    return rows[-1][name] - rows[0][name]


def main(directory):
    runs = {}
    for mode in ("off", "on"):
        rows = json.loads((directory / (mode + ".json")).read_text())
        if len(rows) < 2:
            raise ValueError(f"{mode} has too few readings")
        runs[mode] = rows
        seconds = difference(rows, "elapsed")
        if seconds < 1800:
            raise ValueError(f"{mode} measured only {seconds} s")
        if any(r["elapsed"] <= p["elapsed"] for p, r in zip(rows, rows[1:])):
            raise ValueError(f"{mode} has unordered timestamps")
        cpu = difference(rows, "cpuSeconds")
        samples = difference(rows, "samples")
        if mode == "off" and any(r["samples"] for r in rows):
            raise ValueError("Sampling unexpectedly active during the control run")
        if mode == "on" and samples < 29:
            raise ValueError("Too few monitoring rounds")
        print(f"{mode}: {seconds:.2f} s; readings {len(rows)}; sampling rounds {samples}")
        for k in ("resident", "footprint"):
            data = [r[k] / 1e6 for r in rows]
            print(f"  {k} median {median(data):.4f} MB; peak {max(data):.4f} MB")
        print(f"  CPU {cpu:.6f} s, {100 * cpu / seconds:.6f}% of one core")
        for k in ("interrupts", "idleWakeups", "written", "eventWrites"):
            print(f"  {k} {difference(rows, k)}")
        if mode == "on":
            # The 10-second lab clock also sees repeated copies of the same minute.
            fresh = [r for p, r in zip(rows, rows[1:]) if r["samples"] > p["samples"]]
            print("  distinct rounds observed, disk/swap valid:", len(fresh),
                  sum(r["diskValid"] for r in fresh), sum(r["swapValid"] for r in fresh))
            print("  readable processes (last):", rows[-1]["processCoverage"])

    off, on = runs["off"], runs["on"]
    pairs = [(min(off, key=lambda r: abs(r["elapsed"] - b["elapsed"])), b) for b in on]
    offset = max(abs(a["elapsed"] - b["elapsed"]) for a, b in pairs)
    print(f"Max pairing offset: {offset:.3f} s")
    if offset > 15:
        raise ValueError("The paired runs do not sufficiently overlap")
    for field in ("resident", "footprint"):
        delta = [(b[field] - a[field]) / 1e6 for a, b in pairs]
        print(f"{field} paired delta median {median(delta):.4f} MB; peak {max(delta):.4f} MB")
    for field in ("cpuSeconds", "interrupts", "idleWakeups", "written", "eventWrites", "samples"):
        print(f"delta {field}: {difference(on, field) - difference(off, field):.6f}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
