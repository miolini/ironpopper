#!/usr/bin/env python3
"""
IronPopper vs Original Popper 5.0.0 — Parity & CPU/RAM Benchmark Suite.
Uses `/usr/bin/time -l` (macOS) to capture exact wall time, user+sys CPU time,
and Maximum Resident Set Size (Peak RSS RAM) for every run.
"""
import argparse
import os
import re
import subprocess
import sys

BENCHMARKS = [
    ("kinship-pi",                    False, []),
    ("kinship-ancestor",              False, []),
    ("iggp-minimal-decay-next-value", False, []),
    ("iggp-ultimatium-goal",          False, ["--timeout-steps", "30000"]),
    ("synthesis-alleven",             False, []),
    ("synthesis-contains",            False, []),
    ("synthesis-finddupl",            False, []),
    ("synthesis-length",              False, []),
    ("robots-linear",                 False, []),
    ("noisy-alzheimer_acetyl",        True,  ["--timeout-steps", "30000"]),
]

RE_SOL = re.compile(
    r"Precision:([0-9.]+)\s+Recall:([0-9.]+)\s+TP:(\d+)\s+FN:(\d+)\s+TN:(\d+)\s+FP:(\d+)\s+Size:(\d+)"
)
RE_TIME = re.compile(r"([0-9.]+)\s+real\s+([0-9.]+)\s+user\s+([0-9.]+)\s+sys")
RE_RSS  = re.compile(r"(\d+)\s+maximum resident set size")
RE_ARENA = re.compile(r"arena_peak=(\d+)\s+bytes")


def run_timed(cmd, cwd=None, timeout=90):
    full_cmd = ["/usr/bin/time", "-l"] + cmd
    try:
        proc = subprocess.run(
            full_cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, timeout=timeout
        )
        out = proc.stdout
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        return {"status": "TIMEOUT", "wall_ms": timeout * 1000.0, "cpu_ms": timeout * 1000.0, "rss_mb": 0.0}

    m_sol = RE_SOL.search(out)
    m_time = RE_TIME.search(out)
    m_rss = RE_RSS.search(out)
    m_arena = RE_ARENA.search(out)

    wall_ms = float(m_time.group(1)) * 1000.0 if m_time else 0.0
    cpu_ms = (float(m_time.group(2)) + float(m_time.group(3))) * 1000.0 if m_time else 0.0
    rss_mb = int(m_rss.group(1)) / (1024.0 * 1024.0) if m_rss else 0.0
    arena_mb = int(m_arena.group(1)) / (1024.0 * 1024.0) if m_arena else None

    if m_sol:
        return {
            "status": "OK",
            "prec": float(m_sol.group(1)),
            "rec": float(m_sol.group(2)),
            "tp": int(m_sol.group(3)),
            "fn": int(m_sol.group(4)),
            "tn": int(m_sol.group(5)),
            "fp": int(m_sol.group(6)),
            "size": int(m_sol.group(7)),
            "wall_ms": wall_ms,
            "cpu_ms": cpu_ms,
            "rss_mb": rss_mb,
            "arena_mb": arena_mb,
        }
    return {
        "status": "NOSOL",
        "wall_ms": wall_ms,
        "cpu_ms": cpu_ms,
        "rss_mb": rss_mb,
        "arena_mb": arena_mb,
    }


def fmt_score(r):
    if r["status"] != "OK":
        return r["status"]
    return f"TP:{r['tp']}/{r['tp']+r['fn']} FP:{r['fp']} Sz:{r['size']}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--popper-dir", default="/tmp/popper-ref")
    ap.add_argument("--ironpopper-bin", default="./build/ironpopper")
    ap.add_argument("--metal-bin", default="./build/ironpopper-metal")
    ap.add_argument("--wasm-runner", default="hosts/wasm/run_wasm.mjs")
    ap.add_argument("--metal", action="store_true", help="Benchmark Apple Metal GPU runner instead of WASM")
    ap.add_argument("--timeout", type=int, default=60)
    args = ap.parse_args()

    repo_root = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
    ip_bin = os.path.abspath(os.path.join(repo_root, args.ironpopper_bin))
    metal_bin = os.path.abspath(os.path.join(repo_root, args.metal_bin))
    wasm_js = os.path.abspath(os.path.join(repo_root, args.wasm_runner))

    third_col = "IronPopper Metal GPU (Score / CPU / Peak RSS)" if args.metal else "IronPopper WASM (Score / CPU / Peak RSS)"
    print(f"| Benchmark | Original Popper (Score / CPU / Peak RSS) | IronPopper CPU (Score / CPU / Peak RSS / Arena) | {third_col} | CPU Speedup | RAM Reduction |")
    print(f"| :--- | :--- | :--- | :--- | :---: | :---: |")

    for name, noisy, extra_args in BENCHMARKS:
        ex_dir = os.path.join(args.popper_dir, "examples", name)
        if not os.path.isdir(ex_dir):
            continue

        pop_cmd = ["uv", "run", "--python", "3.14", "popper.py"]
        if noisy:
            pop_cmd.append("--noisy")
        pop_cmd.append(ex_dir)

        ip_cmd = [ip_bin, "--stats"] + extra_args
        if noisy:
            ip_cmd.append("--noisy")
        ip_cmd.append(ex_dir)

        if args.metal:
            third_cmd = [metal_bin, "--stats"] + extra_args
        else:
            third_cmd = ["node", wasm_js] + extra_args
        if noisy:
            third_cmd.append("--noisy")
        third_cmd.append(ex_dir)

        r_pop = run_timed(pop_cmd, cwd=args.popper_dir, timeout=args.timeout)
        r_ip = run_timed(ip_cmd, cwd=repo_root, timeout=args.timeout)
        r_third = run_timed(third_cmd, cwd=repo_root, timeout=args.timeout)

        cpu_spd = f"{r_pop['cpu_ms'] / max(r_ip['cpu_ms'], 0.1):.1f}x" if r_pop["cpu_ms"] > 0 else "-"
        ram_red = f"{r_pop['rss_mb'] / max(r_ip['rss_mb'], 0.01):.1f}x" if r_pop["rss_mb"] > 0 else "-"
        arena_str = f"{r_ip['arena_mb']:.2f} MB" if r_ip.get("arena_mb") is not None else "-"

        print(
            f"| `{name}` "
            f"| {fmt_score(r_pop)} / {r_pop['cpu_ms']:.0f} ms / {r_pop['rss_mb']:.1f} MB "
            f"| {fmt_score(r_ip)} / {r_ip['cpu_ms']:.0f} ms / {r_ip['rss_mb']:.1f} MB / {arena_str} "
            f"| {fmt_score(r_third)} / {r_third['cpu_ms']:.0f} ms / {r_third['rss_mb']:.1f} MB "
            f"| **{cpu_spd}** | **{ram_red}** |"
        )
        sys.stdout.flush()


if __name__ == "__main__":
    main()
