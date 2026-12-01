#!/usr/bin/env python3
"""Export golden point sets for the "Letting Go" composer animation.

The reference model lives in the design scratchpad (not in this repo). Point
`--tools` at the folder containing `v3_engine.py`, `v3_shape.py` and `geom.py`,
then run with the numpy venv:

    python Scripts/export-knot-golden.py \
        --tools /path/to/voice-unravel-deepseek/tools \
        --out Packages/PaseoUI/Tests/PaseoUITests/Fixtures/knot-golden.json

The Swift model (`KnotMotion`, `KnotGeometry`) is evaluated at the same times
by `ComposerKnotParityTests`, which asserts max point error <= 0.05 pt.
"""
import argparse
import json
import sys

import numpy as np


def core_points(frame):
    cores = [st for st in frame["strokes"]
             if st["kind"] in ("thread", "line") and len(st["pts"]) >= 100]
    assert len(cores) == 1, [st["kind"] for st in frame["strokes"]]
    return cores[0]["pts"]


def pad(x):
    return float(f"{x:.9f}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tools", required=True, help="folder with v3_engine.py")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    sys.path.insert(0, args.tools)
    import v3_engine as E

    def sample_intro(name, kind, L, ready, ts):
        session = E.Session(kind, ready=ready, phrases=[])
        samples = []
        for t in ts:
            points = session.shape(float(t))
            samples.append({
                "t": pad(t),
                "u": pad(session.u_of(float(t))),
                "grip": pad(session.grip_of(float(t))),
                "points": [[pad(x), pad(y)] for x, y in points],
            })
        return {
            "name": name, "kind": kind, "L": L, "ready": ready, "t0": 0.0,
            "exitT": None, "muted": False, "levelUser": 0.0,
            "levelAssistant": 0.0, "samples": samples,
        }

    scenarios = []
    scenarios.append(sample_intro("voice", "voice", 263.0, 2.0,
                                  np.linspace(1.10, 8.0, 20)))
    scenarios.append(sample_intro("dictation", "dictation", 163.0, 0.0,
                                  np.linspace(0.55, 5.0, 20)))

    def sample_exit(name, kind, L, ready, stop, ts, phrases=(), assistant=()):
        session = E.Session(kind, ready=ready, stop=stop, phrases=list(phrases),
                            assistant_phrases=list(assistant))
        lu = float(session.level(stop))
        la = float(session.level(stop, assistant=True))
        samples = []
        for t in ts:
            frame = session.frame(float(t), exit_t=stop)
            points = core_points(frame)
            samples.append({
                "t": pad(t), "u": pad(session.u_of(stop)),
                "grip": pad(session.grip_of(stop)),
                "points": [[pad(x), pad(y)] for x, y in points],
            })
        return {
            "name": name, "kind": kind, "L": L, "ready": ready, "t0": 0.0,
            "exitT": stop, "muted": False, "levelUser": pad(lu),
            "levelAssistant": pad(la), "samples": samples,
        }

    stop = 2.55
    scenarios.append(sample_exit("interrupt-mid-pull", "voice", 263.0, 2.0, stop,
                                 np.linspace(stop, stop + 1.05, 20)))
    stop = 5.0
    scenarios.append(sample_exit(
        "exit-from-live", "voice", 263.0, 2.0, stop,
        np.linspace(stop, stop + 1.05, 20),
        phrases=[(4.2, 6.2)], assistant=[(6.8, 8.4)]))
    stop = 1.40
    scenarios.append(sample_exit("dictation-interrupt", "dictation", 163.0, 0.0, stop,
                                 np.linspace(stop, stop + 0.95, 20)))

    doc = {
        "meta": {
            "source": "v3_engine.Session / v3_shape.unknot, Letting Go v3.1",
            "generatedBy": "Scripts/export-knot-golden.py",
            "note": "model-space pt, y down, slot centre at origin; parity tolerance 0.05 pt",
            "voiceL": 263.0, "dictL": 163.0,
        },
        "scenarios": scenarios,
    }
    with open(args.out, "w") as handle:
        json.dump(doc, handle, separators=(",", ":"))
    print(f"wrote {args.out} ({len(scenarios)} scenarios)")


if __name__ == "__main__":
    main()
