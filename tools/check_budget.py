"""CLAUDE.md section 8 gate over parse_log.py JSON. Exits 1 on any breach.

Usage: python tools/check_budget.py out.json [--mfg 3]
"""
import argparse, json, sys

# (key, test, threshold text). A null metric is a breach: no number, no pass.
CHECKS = [
    ("fps_worst_minute", lambda v: v >= 29.5, ">= 29.5"),
    ("present_p95_ms", lambda v: v[1] <= 34.5, "every window p95 <= 34.5 ms"),
    ("present_p99_ms", lambda v: v[1] <= 36.0, "every window p99 <= 36 ms"),
    ("present_max_ms", lambda v: v <= 45.0, "<= 45 ms"),
    ("dropped_per_frame_max", lambda v: v == 0, "0"),
    ("vram_in_use_mb_max", lambda v: v <= 6400, "<= 6400 MB"),
    ("vram_lines_over_budget", lambda v: v == 0, "never over budget"),
    ("shared_spill_mb_max", lambda v: v <= 300, "<= 300 MB"),
    ("refusals_per_s", lambda v: v <= 200, "<= 200/s"),
    ("draws_per_frame_p95", lambda v: v <= 4500, "<= 4500 sustained"),
    ("draws_per_frame", lambda v: v[1] <= 6000, "peak <= 6000"),
    ("prepare_ms_p99", lambda v: v <= 4.5, "<= 4.5 ms"),
    ("pso_waits_in_play", lambda v: v == 0, "0 runtime PSO waits"),
    ("system_commit_mb_max", lambda v: v <= 26 * 1024, "<= 26 GB"),
]
MFG = [
    ("mfg_multiplier", "armed at the asked multiplier"),
    ("mfg_reserve_mb", "reserve pool allocated"),
    ("mfg_footprint_mb", "measured footprint"),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("json")
    ap.add_argument("--mfg", type=int)
    a = ap.parse_args()
    run = json.load(open(a.json, encoding="utf-8"))
    bad = 0
    for key, ok, want in CHECKS:
        v = run.get(key)
        good = v is not None and ok(v)
        bad += not good
        print(f"{'PASS' if good else 'FAIL'}  {key} = {v}  (want {want})")
    if a.mfg:
        for key, want in MFG:
            v = run.get(key)
            good = v is not None and (key != "mfg_multiplier" or v == a.mfg)
            bad += not good
            print(f"{'PASS' if good else 'FAIL'}  {key} = {v}  (want {want})")
    print(f"{bad} breach(es)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
