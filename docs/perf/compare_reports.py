#!/usr/bin/env python3
"""Compare two Paseo performance-baseline report.json files.

Usage:
    python3 docs/perf/compare_reports.py OLD.json NEW.json [--worse-pct 15]

Both files are the `report.json` written by `PaseoUITests/PerfBaselineHarnessTests` to
`HARNESS_OUT`. A full-class run holds every journey; a single `only_testing` run holds one.
Journeys are merged by name, so a full report can be compared with a per-journey rerun.

For each journey the script prints the median across its runs of the headline latency, the p95
frame time, the hitch time ratio, the fixed-16.67 ms hitch time ratio and the memory delta, plus
the percentage change. Run 1 of a journey is skipped when the report marks it as a warmup
(`warmupRuns` in the consolidated report, or a name ending in "(warmup)"); the per-run tables keep
it.

The baseline report's `spread` table carries the coefficient of variation for each metric. A
change inside that CV is marked `noise` and does not count as a regression, because three runs
cannot resolve it. Exit status is 1 when a journey is missing from either file or a non-noise
headline number got worse by more than --worse-pct. --warn-only always exits 0, for a CI step
that prints the comparison without gating.
"""

import argparse
import json
import statistics
import sys


def load(path):
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    journeys = {}
    for journey in data.get("journeys", []):
        name = journey["name"]
        entry = journeys.setdefault(
            name,
            {
                "latencyLabel": journey["latencyLabel"],
                "warmupRuns": journey.get("warmupRuns", 0),
                "runs": [],
            },
        )
        entry["runs"].extend(journey.get("runs", []))
    noise = {
        row["name"]: row.get("metrics", {})
        for row in data.get("spread", [])
        if isinstance(row, dict) and "name" in row
    }
    return journeys, noise


def usable_runs(journey):
    runs = journey["runs"]
    warmup = journey.get("warmupRuns", 0)
    return runs[warmup:] or runs


def median(values):
    values = [float(value) for value in values if value is not None]
    return statistics.median(values) if values else 0.0


def summarize(journey):
    runs = usable_runs(journey)
    label = journey["latencyLabel"]
    frames = [run.get("frames", {}) for run in runs]

    def delta(run):
        return run.get("memoryDeltaMB", run.get("peakMB", 0.0))

    return {
        "label": label,
        "has_delta": any("memoryDeltaMB" in run for run in runs),
        "latency": median(run.get(label) for run in runs),
        "p95": median(frame.get("p95ms") for frame in frames),
        "hitch": median(frame.get("hitchTimeRatio") for frame in frames),
        "reference_hitch": median(frame.get("referenceHitchTimeRatio") for frame in frames),
        "memory": median(delta(run) for run in runs),
    }


def change(old, new):
    if old == 0:
        return "n/a"
    return f"{(new - old) / old * 100:+.1f}%"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("old")
    parser.add_argument("new")
    parser.add_argument("--worse-pct", type=float, default=15.0)
    parser.add_argument(
        "--warn-only", action="store_true",
        help="print the comparison but exit 0 (for a non-gating CI step)")
    args = parser.parse_args()

    old, old_noise = load(args.old)
    new, _ = load(args.new)
    missing = sorted(set(old) ^ set(new))
    regressions = []

    print(f"{'Journey':44} {'metric':14} {'old':>8} {'new':>8} {'change':>9} {'noise':>7}")
    print("-" * 94)
    for name in sorted(set(old) & set(new)):
        before = summarize(old[name])
        after = summarize(new[name])
        noise_keys = {
            "latency": before["label"],
            "p95": "p95frameMs",
            "hitch": "hitchTimeRatio",
            "reference_hitch": "referenceHitchTimeRatio",
            "memory": "memoryDeltaMB",
        }
        for metric in ("latency", "p95", "hitch", "reference_hitch", "memory"):
            if metric == "latency" and before["label"] != after["label"]:
                print(
                    f"{name[:44]:44} {'latency':14} "
                    f"{'--':>8} {'--':>8} n/a (label {before['label']} -> {after['label']})"
                )
                continue
            if metric == "memory" and before["has_delta"] != after["has_delta"]:
                print(
                    f"{name[:44]:44} {'memory':14} "
                    f"{'--':>8} {'--':>8} n/a (peak -> journey delta)"
                )
                continue
            scale = 100 if metric in ("hitch", "reference_hitch") else 1
            display_before = before[metric] * scale
            display_after = after[metric] * scale
            noise = old_noise.get(name, {}).get(noise_keys[metric], {}).get("cv", 0.0) * 100
            worse = 0.0
            if before[metric] > 0:
                worse = (after[metric] - before[metric]) / before[metric] * 100
            is_noise = noise > 0 and 0 < worse <= noise
            print(
                f"{name[:44]:44} {metric:14} {display_before:8.2f} {display_after:8.2f} "
                f"{change(display_before, display_after):>9} {noise:6.1f}%"
                + (" noise" if is_noise else "")
            )
            if (
                metric in ("latency", "p95", "hitch", "reference_hitch")
                and before[metric] > 0
                and worse > args.worse_pct
                and not is_noise
            ):
                regressions.append(f"{name} {metric} +{worse:.1f}%")
        print()

    for name in missing:
        print(f"journey only in one report: {name}", file=sys.stderr)
    for regression in regressions:
        print(f"regression over {args.worse_pct:.0f}%: {regression}", file=sys.stderr)

    if args.warn_only:
        return 0
    return 1 if missing or regressions else 0


if __name__ == "__main__":
    sys.exit(main())
