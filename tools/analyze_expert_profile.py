#!/usr/bin/env python3
"""tools/analyze_expert_profile.py - offline analysis for Stage 3 expert-usage profiling.

Formats are taken from the Basalt source (CONFIRMED), not guessed:

  .prof   src/core/expert_cache.cpp read_expert_profile/write_expert_profile:
          header = 5 x uint32 LE: version, n_layers, n_expert, slots, n_ranked
          body   = n_ranked x (uint16 layer, uint16 expert), rank 0 = highest priority
  routing src/models/qwen4exp/load/engine_local.cpp drive_pool/drive_pool_multi:
          stream of records: int32 layer, int32 k, k x int32 expert_id, k x float weight
          (serve path writes zero weights; zeros read as unit weights - rank by frequency)
  report  text counters from src/models/qwen4exp/cli/report.cpp (--stats)

Subcommands: prof | routing | report | compare. Stdlib only. Never modifies Basalt files.
"""
import argparse
import struct
import sys
from collections import Counter, defaultdict


def read_prof(path):
    with open(path, "rb") as f:
        raw = f.read()
    if len(raw) < 20:
        raise ValueError("file too short for header")
    version, nl, ne, slots, n_ranked = struct.unpack_from("<5I", raw, 0)
    need = 20 + n_ranked * 4
    if len(raw) < need:
        raise ValueError(f"truncated: need {need} bytes, have {len(raw)}")
    pairs = []
    for i in range(n_ranked):
        l, e = struct.unpack_from("<HH", raw, 20 + i * 4)
        pairs.append((l, e))
    return {"version": version, "n_layers": nl, "n_expert": ne, "slots": slots,
            "n_ranked": n_ranked, "pairs": pairs}


def write_prof(path, nl, ne, slots, pairs):
    with open(path, "wb") as f:
        f.write(struct.pack("<5I", 1, nl, ne, slots, len(pairs)))
        for l, e in pairs:
            f.write(struct.pack("<HH", l, e))


def cmd_prof(a):
    p = read_prof(a.path)
    print(f"file        : {a.path}")
    print(f"version     : {p['version']}")
    print(f"geometry    : {p['n_layers']} layers x {p['n_expert']} experts, slots={p['slots']}")
    print(f"ranked pairs: {p['n_ranked']}")
    n = a.top
    print(f"top {n} pairs (rank, layer, expert):")
    for i, (l, e) in enumerate(p["pairs"][:n]):
        print(f"  {i:5d}  layer {l:3d}  expert {e:3d}")
    per_layer = defaultdict(list)
    for i, (l, e) in enumerate(p["pairs"]):
        per_layer[l].append((i, e))
    print("per-layer best expert (rank, expert):")
    for l in sorted(per_layer):
        r, e = per_layer[l][0]
        print(f"  layer {l:3d}: expert {e:3d} (rank {r})")
    if a.csv:
        import csv
        with open(a.csv, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["rank", "layer", "expert"])
            for i, (l, e) in enumerate(p["pairs"]):
                w.writerow([i, l, e])
        print(f"csv: {a.csv}")
    return p


def read_routing(path):
    with open(path, "rb") as f:
        raw = f.read()
    freq = Counter()            # (layer, expert) -> routed-token count
    per_token_layer = Counter() # layer -> records
    tokens = 0
    at = 0
    bad = 0
    while at + 8 <= len(raw):
        layer, k = struct.unpack_from("<ii", raw, at)
        at += 8
        if k < 0 or k > 64 or at + 4 * k + 4 * k > len(raw):
            bad += 1
            break
        ids = struct.unpack_from("<" + "i" * k, raw, at)
        at += 4 * k
        at += 4 * k  # weights (zeros = unit on the serve path)
        tokens += 1
        per_token_layer[layer] += 1
        for e in ids:
            freq[(layer, e)] += 1
    return freq, tokens, per_token_layer, bad


def cmd_routing(a):
    freq, tokens, per_layer, bad = read_routing(a.path)
    total_routed = sum(freq.values())
    print(f"file           : {a.path}")
    print(f"records        : {tokens} (one per token per layer), malformed stops: {bad}")
    print(f"routed ids     : {total_routed}")
    print(f"distinct pairs : {len(freq)} of {a.nl * a.ne} possible")
    print("top 20 (layer, expert) by routed frequency:")
    for (l, e), c in freq.most_common(20):
        print(f"  layer {l:3d} expert {e:3d}  count {c:7d}  ({100.0*c/max(total_routed,1):.3f}%)")
    # reuse distance (in records) per pair - cheap offline approximation
    last = {}
    dist_sum = Counter()
    dist_n = Counter()
    at = 0
    idx = 0
    with open(a.path, "rb") as f:
        raw = f.read()
    while at + 8 <= len(raw):
        layer, k = struct.unpack_from("<ii", raw, at)
        at += 8
        if k < 0 or k > 64 or at + 8 * k > len(raw):
            break
        ids = struct.unpack_from("<" + "i" * k, raw, at)
        at += 8 * k
        for e in ids:
            key = (layer, e)
            if key in last:
                d = idx - last[key]
                dist_sum[key] += d
                dist_n[key] += 1
            last[key] = idx
        idx += 1
    if dist_n:
        mean_d = {k: dist_sum[k] / dist_n[k] for k in dist_n}
        hot = [k for k, _ in freq.most_common(10)]
        print("mean reuse distance (records) for top-10 hot pairs:")
        for k in hot:
            if k in mean_d:
                print(f"  layer {k[0]:3d} expert {k[1]:3d}  mean distance {mean_d[k]:.1f} records")
    if a.make_prof:
        ranked = [pair for pair, _ in freq.most_common()]
        slots = a.nl * a.ne
        write_prof(a.make_prof, a.nl, a.ne, slots, ranked)
        print(f"wrote frequency-ranked profile: {a.make_prof} ({len(ranked)} pairs)")
        print("use as a NEW experimental input (e.g. --expert-profile); never overwrite the shipped profile.")


def cmd_report(a):
    text = open(a.path, encoding="utf-8", errors="replace").read()
    keys = ["R4 expert-cache hits", "R4 overlap", "expert blobs", "the CPU expert pool",
            "adaptive tier", "expert tiers", "pcie experts", "per token", "token host phases",
            "accepted", "sfx"]
    found = {}
    for line in text.splitlines():
        for k in keys:
            if k in line:
                found.setdefault(k, []).append(line.strip())
    for k in keys:
        if k in found:
            for ln in found[k][:3]:
                print(ln)
        else:
            print(f"[not found] {k}")
    print("\n(Counters defined in src/models/qwen4exp/cli/report.cpp; copy the full --stats block "
          "into bench-results for the record.)")


def cmd_compare(a):
    A = read_prof(a.a)
    B = read_prof(b_path := a.b)
    sa, sb = set(A["pairs"]), set(B["pairs"])
    n = min(len(sa), len(sb))
    print(f"A: {a.a} ({len(sa)} pairs)")
    print(f"B: {b_path} ({len(sb)} pairs)")
    print(f"intersection: {len(sa & sb)}")
    for k in (64, 256, 1024, 4096):
        ta = set(A["pairs"][:k])
        tb = set(B["pairs"][:k])
        inter = len(ta & tb)
        print(f"top-{k} overlap: {inter}/{k} = {100.0*inter/max(k,1):.1f}%")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p1 = sub.add_parser("prof", help="parse a .prof expert profile")
    p1.add_argument("path"); p1.add_argument("--top", type=int, default=20); p1.add_argument("--csv")
    p1.set_defaults(func=cmd_prof)
    p2 = sub.add_parser("routing", help="parse a --dump-routing binary and rank pairs")
    p2.add_argument("path"); p2.add_argument("--nl", type=int, default=40); p2.add_argument("--ne", type=int, default=256)
    p2.add_argument("--make-prof")
    p2.set_defaults(func=cmd_routing)
    p3 = sub.add_parser("report", help="extract expert counters from a --stats text log")
    p3.add_argument("path"); p3.set_defaults(func=cmd_report)
    p4 = sub.add_parser("compare", help="top-k overlap between two profiles")
    p4.add_argument("a"); p4.add_argument("b"); p4.set_defaults(func=cmd_compare)
    a = ap.parse_args()
    a.func(a)


if __name__ == "__main__":
    sys.exit(main())
