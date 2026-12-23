#!/usr/bin/env python3
"""Fails when the tests cover less of the fan logic than the recorded minimum.

The logic files are compiled into several test targets. A line counts as covered when any
target covers it, so each file takes its best target. Usage:
    scripts/coverage-gate.py RESULT.xcresult [--record]
"""
import json, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
THRESHOLD_FILE = os.path.join(ROOT, "scripts", "coverage-threshold.json")
# Pure logic that decides fan speeds, profiles and sync. Interface, SMC and helper code
# need hardware or a window and are checked by hand.
FILES = [
    "Models/FanProfile.swift", "Models/TriggerRule.swift", "Models/FanControlState.swift",
    "Models/FanSpeedRequest.swift", "Models/FanModeFeedback.swift", "Models/RefreshPolicy.swift",
    "Core/SettingsSnapshot.swift", "Core/ThermalController.swift", "Core/SystemStatus.swift",
    "Core/AppUpdate.swift",
]
MARGIN = 2.0  # percentage points below the recorded level that still pass


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    report = json.loads(subprocess.run(
        ["xcrun", "xccov", "view", "--report", "--json", sys.argv[1]],
        check=True, capture_output=True, text=True).stdout)
    best = {}
    for target in report.get("targets", []):
        for entry in target.get("files", []):
            path = os.path.relpath(os.path.realpath(entry["path"]), ROOT)
            if path in FILES and entry["executableLines"] > 0:
                if path not in best or entry["coveredLines"] > best[path][0]:
                    best[path] = (entry["coveredLines"], entry["executableLines"])
    missing = [f for f in FILES if f not in best]
    if missing:
        sys.exit("coverage gate: no coverage data for " + ", ".join(missing))
    covered = sum(c for c, _ in best.values())
    total = sum(t for _, t in best.values())
    percent = 100.0 * covered / total
    for path in FILES:
        c, t = best[path]
        print(f"  {100.0 * c / t:6.1f}%  {path}")
    print(f"coverage gate: {percent:.1f}% of fan logic ({covered}/{total} lines)")
    if "--record" in sys.argv:
        with open(THRESHOLD_FILE, "w") as f:
            json.dump({"percent": round(percent, 1)}, f)
            f.write("\n")
        print(f"recorded {percent:.1f}%")
        return
    with open(THRESHOLD_FILE) as f:
        recorded = json.load(f)["percent"]
    minimum = recorded - MARGIN
    if percent < minimum:
        sys.exit(f"coverage gate FAILED: {percent:.1f}% < {minimum:.1f}% (recorded {recorded}% minus {MARGIN})")
    print(f"coverage gate passed: minimum {minimum:.1f}%")


if __name__ == "__main__":
    main()
