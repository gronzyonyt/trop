"""Summarize a larp/OurRepo play.log into the CLAUDE.md section 10 metrics (JSON).

Usage: python tools/parse_log.py logs/play.log [--json out.json]
Accepts larp_* and ourrepo_* module prefixes. Only 5-second windows "in the world"
(>= 500 draws a frame, the session watch's own scene-break line) count for frame metrics.
Metrics the log does not carry (MFG state, input latency) are null.
"""
import argparse, json, re, statistics, sys

ANSI = re.compile(r"\x1b\[[0-9;]*m")
NUM = r"([\d.]+)"
PRESENTS = re.compile(r"(?:larp|ourrepo)_gpu::host: times between presents over (\d+) frames: shortest " + NUM
                      + r" ms, median " + NUM + r", 95th percentile " + NUM + r", 99th " + NUM + r", longest " + NUM)
FRAME = re.compile(r"(?:larp|ourrepo)_gpu::host: " + NUM + r" fps, " + NUM + r" ms/frame \(" + NUM
                   + r" ms preparing.*?(\d+) draws/frame; dropped per frame: (\d+) without a host pipeline \((\d+) being made\)"
                   + r".*?(?:about (\d+)% busy)?$")
CARD = re.compile(r"card's own in use (\d+) MB of a budget of (\d+) MB, the PC's shared with the card in use (\d+) MB")
REFUSE = re.compile(r"streamed memory: (\d+) refusals .*? in the last (\d+) s")
WATCH = re.compile(r"session watch .*?minute (\d+): in the world " + NUM + r" fps")
STREAMED = re.compile(r"streamed textures (\d+)")
FREE_HEAP = re.compile(r"free in the layer's heaps on the card (\d+)")
FREE_STREAM = re.compile(r"free in the streamed textures' heaps (\d+)")
SHADOW = re.compile(r"objects waiting for one to finish (\d+); process commit (\d+) MB; system commit (\d+) of (\d+) MB")
PSO_WAIT = re.compile(r"waited for its pipeline in play ms=(\d+)")


def rng(xs):
    return [min(xs), max(xs)] if xs else None


def pct(xs, p):
    if not xs:
        return None
    s = sorted(xs)
    return s[min(len(s) - 1, int(round(p / 100 * (len(s) - 1))))]


def parse(lines):
    pending = None  # the presents line waits for its frame line (logged right after it)
    win, cards, refusals, watch_fps = [], [], [], []
    streamed, free_heap, free_stream, waiting, commit, pso_waits = [], [], [], [], [], []
    for raw in lines:
        line = ANSI.sub("", raw).rstrip()
        if m := PRESENTS.search(line):
            pending = [float(g) for g in m.groups()]
        elif (m := FRAME.search(line)) and pending:
            fps, ms, prep, draws, dropped, made, busy = m.groups()
            if int(draws) >= 500:
                win.append(dict(frames=pending[0], p50=pending[2], p95=pending[3], p99=pending[4], max=pending[5],
                                fps=float(fps), prep=float(prep), draws=int(draws), dropped=int(dropped),
                                made=int(made), busy=int(busy) if busy else None))
            pending = None
        elif m := CARD.search(line):
            cards.append(tuple(int(g) for g in m.groups()))
        elif m := REFUSE.search(line):
            refusals.append((int(m.group(1)), int(m.group(2))))
        elif m := SHADOW.search(line):
            waiting.append(int(m.group(1)))
            commit.append((int(m.group(2)), int(m.group(3)), int(m.group(4))))
        if m := WATCH.search(line):
            watch_fps.append(float(m.group(2)))
            for rx, out in ((STREAMED, streamed), (FREE_HEAP, free_heap), (FREE_STREAM, free_stream)):
                if mm := rx.search(line):
                    out.append(int(mm.group(1)))
        if m := PSO_WAIT.search(line):
            pso_waits.append(int(m.group(1)))

    frames = sum(w["frames"] for w in win)
    fps = sum(w["fps"] * w["frames"] for w in win) / frames if frames else None
    over = [c for c in cards if c[0] > c[1]]
    ref_n = sum(r[0] for r in refusals)
    ref_s = sum(r[1] for r in refusals)
    busy = [w["busy"] for w in win if w["busy"] is not None]
    return {
        "world_windows": len(win),
        "fps_sustained": round(fps, 2) if fps else None,
        "fps_worst_minute": min(watch_fps) if watch_fps else None,
        "fps_best_minute": max(watch_fps) if watch_fps else None,
        "present_p50_ms": rng([w["p50"] for w in win]),
        "present_p95_ms": rng([w["p95"] for w in win]),
        "present_p99_ms": rng([w["p99"] for w in win]),
        "present_max_ms": max((w["max"] for w in win), default=None),
        "present_p95_ms_median_window": statistics.median([w["p95"] for w in win]) if win else None,
        "windows_with_frame_over_45ms": sum(w["max"] > 45 for w in win),
        "dropped_per_frame_max": max((w["dropped"] for w in win), default=None),
        "vram_in_use_mb_max": max((c[0] for c in cards), default=None),
        "vram_budget_mb_min": min((c[1] for c in cards), default=None),
        "vram_lines_over_budget": len(over),
        "vram_last": list(cards[-1][:2]) if cards else None,
        "shared_spill_mb_max": max((c[2] for c in cards), default=None),
        "refusals_total": ref_n,
        "refusals_per_s": round(ref_n / ref_s, 1) if ref_s else 0,
        "refusals_per_s_worst_line": round(max((r[0] / r[1] for r in refusals), default=0), 1),
        "streamed_textures_mb": rng(streamed),
        "free_in_heaps_mb_min": min(free_heap, default=None),
        "free_in_streamed_heaps_mb_min": min(free_stream, default=None),
        "draws_per_frame": rng([w["draws"] for w in win]),
        "draws_per_frame_p95": pct([w["draws"] for w in win], 95),
        "prepare_ms": rng([w["prep"] for w in win]),
        "prepare_ms_p99": pct([w["prep"] for w in win], 99),
        "gpu_busy_pct": rng(busy),
        "objects_waiting": rng(waiting),
        "process_commit_mb_max": max((c[0] for c in commit), default=None),
        "system_commit_mb_max": max((c[1] for c in commit), default=None),
        "commit_limit_mb": commit[-1][2] if commit else None,
        "pso_being_made_max": max((w["made"] for w in win), default=None),
        "pso_waits_in_play": len(pso_waits),
        "pso_wait_ms_max": max(pso_waits, default=None),
        "mfg_state_transitions": None, "mfg_multiplier": None, "mfg_reserve_mb": None,
        "mfg_footprint_mb": None, "input_to_present_ms": None,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("--json")
    a = ap.parse_args()
    with open(a.log, encoding="utf-8", errors="replace") as f:
        out = parse(f)
    text = json.dumps(out, indent=2)
    if a.json:
        with open(a.json, "w", encoding="utf-8") as f:
            f.write(text)
    print(text)


if __name__ == "__main__":
    sys.exit(main())
