#!/usr/bin/env python3
"""tools/analyze_expert_profile.py - offline analysis for expert-usage profiling.

Formats are taken from the Basalt C++ source (CONFIRMED), not guessed:

  .prof   src/core/expert_cache.cpp read_expert_profile (lines 18-97) and
          write_expert_profile (lines 122-167), byte format also asserted by
          tests/core/expert_profile_save_test.cpp:
            header  = 5 x uint32 LE: version, n_layers, n_expert, slots, n_ranked
                      the C++ writer sets slots = n_ranked = ranked.size();
                      the reader accepts any file with n_ranked <= slots
                      (version is read and ignored - a future bump must be warned about)
            pairs   = n_ranked x (uint16 layer, uint16 expert), rank 0 = highest priority
            table   = optional n_layers*n_expert x int32 LE lookup written by the C++ writer:
                      table[layer*n_expert+expert] = rank, or -1 when unranked;
                      the reader ignores trailing bytes, so pairs-only files (as shipped in
                      data/profiles) are valid too - an unparsable tail is a WARNING, a
                      truncated pair list or a bad table is an ERROR
          Validation mirrors the reader exactly: geometry match, n_ranked <= slots,
          n_ranked <= n_layers*n_expert, in-range pairs, no duplicates.

  routing src/models/qwen4exp/load/engine_local.cpp drive_pool/drive_pool_multi:
            stream of records: int32 layer, int32 k, k x int32 expert_id, k x f32 weight
            little-endian; layers are validated against the MODEL geometry (0 <= layer < nl,
            the --nl argument, 40 for the target Qwen4) - not against a fixed engine
            maximum - and k >= 1; a force-killed dump can end mid-record - that is rejected
            with the record index, never silently accepted.

  report  text counters from src/models/qwen4exp/cli/report.cpp (--stats).

Subcommands: prof | routing | report | compare. Stdlib only. Deterministic: identical input
bytes always produce identical output and identical --make-prof files (no timestamps).
"""
import argparse
import hashlib
import json
import math
import struct
import sys
from collections import Counter, defaultdict

TOOL = "analyze_expert_profile.py"
HEADER_SIZE = 20
NATIVE_VERSION = 1
# Layer bounds come from the model geometry nl (read_routing): the engine's arch maximum
# (48) is NOT a valid bound - a dump with layer 40..47 against a 40-layer model must fail.
ROUTING_K_MAX = 4096           # sanity bound; top-k for the target model is 8


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class ProfileError(ValueError):
    pass


def read_prof(path, expect_nl=None, expect_ne=None):
    """Parse + validate a .prof file with the native reader's rules. Raises ProfileError."""
    with open(path, "rb") as f:
        raw = f.read()
    if len(raw) < HEADER_SIZE:
        raise ProfileError(f"{path}: too short for the 20-byte header ({len(raw)} bytes)")
    version, nl, ne, slots, n_ranked = struct.unpack_from("<5I", raw, 0)
    warnings = []
    if version != NATIVE_VERSION:
        warnings.append(f"version {version} != {NATIVE_VERSION}: the native reader ignores the "
                        "field today (expert_cache.cpp '(void) version'); treat as a future format")
    if nl == 0 or ne == 0 or nl > 65535 or ne > 65535:
        raise ProfileError(f"{path}: geometry {nl}x{ne} outside 1..65535")
    if expect_nl is not None and nl != expect_nl:
        raise ProfileError(f"{path}: header is {nl}x{ne} but the model is {expect_nl}x{expect_ne} "
                           "- a profile for a different artifact")
    if expect_ne is not None and ne != expect_ne:
        raise ProfileError(f"{path}: header is {nl}x{ne} but the model is {expect_nl}x{expect_ne} "
                           "- a profile for a different artifact")
    if n_ranked > slots:
        raise ProfileError(f"{path}: n_ranked {n_ranked} > slots {slots} (reader refuses)")
    if n_ranked > nl * ne:
        raise ProfileError(f"{path}: n_ranked {n_ranked} > n_layers*n_expert {nl * ne} "
                           "(reader refuses)")
    need = HEADER_SIZE + n_ranked * 4
    if len(raw) < need:
        raise ProfileError(f"{path}: truncated pair list: need {need} bytes, have {len(raw)}")
    pairs = [struct.unpack_from("<HH", raw, HEADER_SIZE + i * 4) for i in range(n_ranked)]
    seen = set()
    for i, (l, e) in enumerate(pairs):
        if l >= nl or e >= ne:
            raise ProfileError(f"{path}: pair {i} is (layer {l}, expert {e}), out of range "
                               f"for {nl}x{ne}")
        if (l, e) in seen:
            raise ProfileError(f"{path}: duplicate pair {i} (layer {l}, expert {e}) - reader refuses")
        seen.add((l, e))
    # trailing data: the native writer's int32 rank table, or nothing (shipped pairs-only files)
    tail = raw[need:]
    table = None
    if len(tail) == nl * ne * 4:
        table = list(struct.unpack_from(f"<{nl * ne}i", raw, need))
        ranked = set(range(n_ranked))
        seen_ranks = set()
        for idx, v in enumerate(table):
            if v == -1:
                continue
            if v not in ranked:
                raise ProfileError(f"{path}: table[{idx}] = {v} outside [-1, {n_ranked})")
            if v in seen_ranks:
                raise ProfileError(f"{path}: table rank {v} appears twice")
            seen_ranks.add(v)
            want = pairs[v]
            got = divmod(idx, ne)
            if got != want:
                raise ProfileError(f"{path}: table cross-check failed: rank {v} sits at "
                                   f"(layer {got[0]}, expert {got[1]}) but pairs[{v}] = {want}")
        if seen_ranks != ranked:
            missing = sorted(ranked - seen_ranks)[:5]
            raise ProfileError(f"{path}: table never records ranks {missing}")
    elif tail:
        warnings.append(f"{len(tail)} trailing bytes that are neither empty nor a complete "
                        f"{nl}x{ne} rank table - the native reader ignores them")
    return {"version": version, "n_layers": nl, "n_expert": ne, "slots": slots,
            "n_ranked": n_ranked, "pairs": pairs, "table": table, "warnings": warnings,
            "sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)}


def write_prof(path, nl, ne, pairs):
    """Write a .prof byte-for-byte the way write_expert_profile does (header slots = n_ranked,
    pairs, then the int32 rank table), atomically via a .tmp rename."""
    if not (1 <= nl <= 65535 and 1 <= ne <= 65535):
        raise ProfileError(f"write: geometry {nl}x{ne} outside 1..65535 (native writer refuses)")
    if len(pairs) > nl * ne:
        raise ProfileError(f"write: {len(pairs)} pairs exceed n_layers*n_expert {nl * ne}")
    seen = set()
    for (l, e) in pairs:
        if not (0 <= l < nl and 0 <= e < ne):
            raise ProfileError(f"write: pair ({l}, {e}) out of range for {nl}x{ne}")
        if (l, e) in seen:
            raise ProfileError(f"write: duplicate pair ({l}, {e})")
        seen.add((l, e))
    n = len(pairs)
    buf = bytearray()
    buf += struct.pack("<5I", NATIVE_VERSION, nl, ne, n, n)   # slots = ranked.size(), as C++
    for (l, e) in pairs:
        buf += struct.pack("<HH", l, e)
    table = [-1] * (nl * ne)
    for r, (l, e) in enumerate(pairs):
        table[l * ne + e] = r
    buf += struct.pack(f"<{nl * ne}i", *table)
    tmp = path + ".tmp"
    with open(tmp, "wb") as f:
        f.write(buf)
    import os
    os.replace(tmp, path)
    return len(buf)


def cmd_prof(a):
    p = read_prof(a.path, expect_nl=a.expect_nl, expect_ne=a.expect_ne)
    print(f"file        : {a.path}")
    print(f"sha256      : {p['sha256']}  ({p['bytes']} bytes)")
    print(f"version     : {p['version']}" + ("  (WARNING below)" if p["version"] != NATIVE_VERSION else ""))
    print(f"geometry    : {p['n_layers']} layers x {p['n_expert']} experts, slots={p['slots']}, "
          f"n_ranked={p['n_ranked']}")
    print(f"rank table  : {'present and consistent' if p['table'] is not None else 'absent (pairs-only file, reader-accepted)'}")
    for w in p["warnings"]:
        print(f"WARNING     : {w}")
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


def read_routing(path, nl=40, ne=256):
    """Strict routing.bin parse. Raises ProfileError with the record index on any corruption."""
    with open(path, "rb") as f:
        raw = f.read()
    freq = Counter()
    per_token_layer = Counter()
    tokens = 0
    at = 0
    rec = 0
    while at < len(raw):
        if at + 8 > len(raw):
            raise ProfileError(f"{path}: truncated header of record {rec} at byte {at} of "
                               f"{len(raw)} (force-killed dump?)")
        layer, k = struct.unpack_from("<ii", raw, at)
        at += 8
        if layer < 0 or layer >= nl:
            # review fix #5: the bound is the model geometry, not a fixed engine maximum
            raise ProfileError(f"{path}: record {rec}: layer {layer} outside 0..{nl - 1} "
                               f"(geometry {nl}x{ne} layers x experts)")
        if k < 1 or k > ROUTING_K_MAX:
            raise ProfileError(f"{path}: record {rec}: k={k} outside 1..{ROUTING_K_MAX}")
        need = 4 * k + 4 * k
        if at + need > len(raw):
            raise ProfileError(f"{path}: record {rec} truncated: needs {need} bytes for k={k}, "
                               f"have {len(raw) - at} (force-killed dump?)")
        ids = struct.unpack_from(f"<{k}i", raw, at)
        at += 4 * k
        weights = struct.unpack_from(f"<{k}f", raw, at)
        at += 4 * k
        for e in ids:
            if e < 0 or e >= ne:
                raise ProfileError(f"{path}: record {rec} (layer {k and layer}): expert id {e} "
                                   f"outside 0..{ne - 1}")
        for w in weights:
            if not math.isfinite(w):
                raise ProfileError(f"{path}: record {rec}: non-finite weight {w!r}")
        tokens += 1
        per_token_layer[layer] += 1
        for e in ids:
            freq[(layer, e)] += 1
        rec += 1
    if rec == 0:
        raise ProfileError(f"{path}: no complete records (empty trace)")
    return freq, tokens, per_token_layer, {"sha256": hashlib.sha256(raw).hexdigest(),
                                           "bytes": len(raw), "records": rec}


def cmd_routing(a):
    freq, tokens, per_layer, meta = read_routing(a.path, a.nl, a.ne)
    total_routed = sum(freq.values())
    print(f"file           : {a.path}")
    print(f"sha256         : {meta['sha256']}  ({meta['bytes']} bytes)")
    print(f"records        : {tokens} (one per token per layer), geometry {a.nl}x{a.ne}")
    print(f"routed ids     : {total_routed}")
    print(f"distinct pairs : {len(freq)} of {a.nl * a.ne} possible")
    print("top 20 (layer, expert) by routed frequency:")
    for (l, e), c in freq.most_common(20):
        print(f"  layer {l:3d} expert {e:3d}  count {c:7d}  ({100.0 * c / max(total_routed, 1):.3f}%)")
    # reuse distance (in records) per pair - offline approximation from the dump
    last = {}
    dist_sum = Counter()
    dist_n = Counter()
    with open(a.path, "rb") as f:
        raw = f.read()
    at = 0
    idx = 0
    while at < len(raw):
        layer, k = struct.unpack_from("<ii", raw, at)
        at += 8 + 8 * k
        ids = struct.unpack_from(f"<{k}i", raw, at - 4 * k)
        for e in ids:
            key = (layer, e)
            if key in last:
                dist_sum[key] += idx - last[key]
                dist_n[key] += 1
            last[key] = idx
        idx += 1
    if dist_n:
        mean_d = {k: dist_sum[k] / dist_n[k] for k in dist_n}
        print("mean reuse distance (records) for top-10 hot pairs:")
        for k, _ in freq.most_common(10):
            if k in mean_d:
                print(f"  layer {k[0]:3d} expert {k[1]:3d}  mean distance {mean_d[k]:.1f} records")
    if a.make_prof:
        # deterministic: exact count desc, then layer, then expert
        ranked = sorted(freq.keys(), key=lambda le: (-freq[le], le[0], le[1]))
        size = write_prof(a.make_prof, a.nl, a.ne, ranked)
        manifest = {
            "tool": TOOL,
            "source_trace": {"path": a.path, "sha256": meta["sha256"], "records": meta["records"]},
            "geometry": {"n_layers": a.nl, "n_expert": a.ne},
            "ranked_by": "routed frequency desc, then layer, then expert (deterministic)",
            "output": {"path": a.make_prof, "bytes": size, "sha256": sha256_file(a.make_prof)},
        }
        mpath = a.make_prof + ".manifest.json"
        with open(mpath, "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=2, sort_keys=True)
            f.write("\n")
        print(f"wrote frequency-ranked profile: {a.make_prof} ({len(ranked)} pairs, "
              f"sha256 {manifest['output']['sha256']})")
        print(f"manifest: {mpath}")
        print("use as a NEW experimental input (e.g. --expert-profile); never overwrite "
              "data/profiles.")


def cmd_report(a):
    text = open(a.path, encoding="utf-8", errors="replace").read()
    print(f"file: {a.path}  sha256: {hashlib.sha256(text.encode('utf-8', 'replace')).hexdigest()}")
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
    A = read_prof(a.a, expect_nl=a.expect_nl, expect_ne=a.expect_ne)
    B = read_prof(a.b, expect_nl=a.expect_nl, expect_ne=a.expect_ne)
    la, lb = len(A["pairs"]), len(B["pairs"])
    print(f"A: {a.a} ({la} ranked pairs, sha256 {A['sha256'][:12]})")
    print(f"B: {a.b} ({lb} ranked pairs, sha256 {B['sha256'][:12]})")
    if la == 0 or lb == 0:
        print("overlap: UNDEFINED - one of the profiles ranks nothing (empty profile)")
        return
    n = min(a.k, la, lb)
    note = ""
    if n < a.k:
        note = f" (K={a.k} truncated by profile length to n={n})"
    ta = set(A["pairs"][:n])
    tb = set(B["pairs"][:n])
    inter = len(ta & tb)
    print(f"top-{n} intersection over effective K={n}: {inter}/{n} = {100.0 * inter / n:.1f}%{note}")
    print("metric definition: |top_n(A) INTERSECT top_n(B)| / n where n = min(K, len(A), len(B)) "
          "- NOT divided by K when a profile is shorter")
    sa = set(A["pairs"])
    sb = set(B["pairs"])
    print(f"full-list intersection: {len(sa & sb)} distinct pairs, "
          f"jaccard {100.0 * len(sa & sb) / max(len(sa | sb), 1):.1f}%")


def parse_args(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p1 = sub.add_parser("prof", help="parse + validate a .prof expert profile")
    p1.add_argument("path")
    p1.add_argument("--top", type=int, default=20)
    p1.add_argument("--csv")
    p1.add_argument("--expect-nl", type=int, default=None)
    p1.add_argument("--expect-ne", type=int, default=None)
    p1.set_defaults(func=cmd_prof)
    p2 = sub.add_parser("routing", help="parse + validate a --dump-routing binary, rank pairs")
    p2.add_argument("path")
    p2.add_argument("--nl", type=int, default=40, help="expected layers (Qwen4 target: 40)")
    p2.add_argument("--ne", type=int, default=256, help="expected experts (Qwen4 target: 256)")
    p2.add_argument("--make-prof", help="write a native-format .prof ranked by routed frequency")
    p2.set_defaults(func=cmd_routing)
    p3 = sub.add_parser("report", help="extract expert counters from a --stats text log")
    p3.add_argument("path")
    p3.set_defaults(func=cmd_report)
    p4 = sub.add_parser("compare", help="top-K overlap between two profiles (effective-K metric)")
    p4.add_argument("a")
    p4.add_argument("b")
    p4.add_argument("--k", type=int, default=256)
    p4.add_argument("--expect-nl", type=int, default=None)
    p4.add_argument("--expect-ne", type=int, default=None)
    p4.set_defaults(func=cmd_compare)
    return ap.parse_args(argv)


def main(argv=None):
    a = parse_args(argv)
    a.func(a)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except ProfileError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(2)
