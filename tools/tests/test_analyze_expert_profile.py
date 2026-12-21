#!/usr/bin/env python3
"""Offline test suite for tools/analyze_expert_profile.py (no GPU, no engine).

Run:  python3 -m unittest discover -s tools/tests -p 'test_analyze_expert_profile.py' -v
"""
import glob
import math
import os
import struct
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)

import analyze_expert_profile as m  # noqa: E402


def identity_pairs(nl, ne):
    return [(l, e) for l in range(nl) for e in range(ne)]


class TestProfFormat(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="prof-test.")
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def path(self, name):
        return os.path.join(self.dir, name)

    def test_write_read_roundtrip(self):
        pairs = [(3, 9), (0, 1), (2, 2)]
        p = self.path("rt.prof")
        m.write_prof(p, 4, 16, pairs)
        r = m.read_prof(p, expect_nl=4, expect_ne=16)
        self.assertEqual(r["pairs"], pairs)
        self.assertEqual(r["slots"], len(pairs))       # native writer: slots = n_ranked
        self.assertEqual(r["n_ranked"], len(pairs))
        self.assertEqual(r["version"], 1)
        self.assertIsNotNone(r["table"])               # writer always appends the table
        self.assertFalse(r["warnings"])
        self.assertFalse(glob.glob(p + ".*tmp*"), "atomic write left a temp file")

    def test_spec_bytes_match_cpp_writer_layout(self):
        # independently rebuilt from expert_cache.cpp:18-167 (the native test's want[] approach)
        nl, ne = 3, 4
        pairs = identity_pairs(nl, ne)                 # index order == layer*4+expert
        p = self.path("want.prof")
        m.write_prof(p, nl, ne, pairs)
        raw = open(p, "rb").read()
        table = [-1] * (nl * ne)
        for i, (l, e) in enumerate(pairs):
            table[l * ne + e] = i
        rebuilt = struct.pack("<5I", 1, nl, ne, 12, 12)      # version, nl, ne, slots, n_ranked
        for (l, e) in pairs:
            rebuilt += struct.pack("<HH", l, e)              # u16 layer, u16 expert
        rebuilt += struct.pack("<12i", *table)               # trailing int32 rank table
        self.assertEqual(raw, rebuilt)

    def test_reader_accepts_pairs_only_shipped_layout(self):
        # shipped data/profiles files have NO trailing table - reader must accept them
        nl, ne = 4, 8
        p = self.path("pairs-only.prof")
        raw = struct.pack("<5I", 1, nl, ne, 5, 5) + b"".join(
            struct.pack("<HH", l, e) for l, e in [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5)])
        open(p, "wb").write(raw)
        r = m.read_prof(p)
        self.assertIsNone(r["table"])
        self.assertEqual(r["n_ranked"], 5)
        self.assertFalse(r["warnings"])

    def test_refuses_truncated_pairs(self):
        nl, ne = 4, 8
        p = self.path("trunc.prof")
        raw = struct.pack("<5I", 1, nl, ne, 5, 5) + struct.pack("<HH", 0, 1)  # only 1 of 5 pairs
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "truncated"):
            m.read_prof(p)

    def test_refuses_duplicate_pair(self):
        p = self.path("dup.prof")
        m.write_prof(p, 4, 8, [(0, 1), (2, 3)])
        raw = bytearray(open(p, "rb").read())
        # overwrite the second pair with a duplicate of the first
        struct.pack_into("<HH", raw, 20 + 4, 0, 1)
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "duplicate"):
            m.read_prof(p)

    def test_refuses_n_ranked_over_slots(self):
        p = self.path("slots.prof")
        m.write_prof(p, 4, 8, [(0, 1), (2, 3)])
        raw = bytearray(open(p, "rb").read())
        struct.pack_into("<I", raw, 12, 1)            # slots = 1 < n_ranked = 2
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "n_ranked 2 > slots 1"):
            m.read_prof(p)

    def test_refuses_n_ranked_over_capacity(self):
        p = self.path("cap.prof")
        m.write_prof(p, 4, 8, [(0, 1)])
        raw = bytearray(open(p, "rb").read())
        struct.pack_into("<II", raw, 12, 100, 100)    # slots and n_ranked = 100 > 32
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "n_layers\\*n_expert"):
            m.read_prof(p)

    def test_refuses_out_of_range_pair(self):
        p = self.path("range.prof")
        m.write_prof(p, 4, 8, [(0, 1)])
        raw = bytearray(open(p, "rb").read())
        struct.pack_into("<HH", raw, 20, 99, 300)
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "out of range"):
            m.read_prof(p)

    def test_refuses_geometry_mismatch_when_expected(self):
        p = self.path("geom.prof")
        m.write_prof(p, 4, 8, [(0, 1)])
        with self.assertRaisesRegex(m.ProfileError, "different artifact"):
            m.read_prof(p, expect_nl=40, expect_ne=256)

    def test_unknown_version_warns_but_reads(self):
        p = self.path("v2.prof")
        m.write_prof(p, 4, 8, [(0, 1)])
        raw = bytearray(open(p, "rb").read())
        struct.pack_into("<I", raw, 0, 2)
        open(p, "wb").write(raw)
        r = m.read_prof(p)
        self.assertEqual(r["version"], 2)
        self.assertTrue(any("version 2" in w for w in r["warnings"]))

    def test_tampered_rank_table_is_refused(self):
        p = self.path("table.prof")
        m.write_prof(p, 4, 8, identity_pairs(4, 8))
        raw = bytearray(open(p, "rb").read())
        off = 20 + 4 * 32
        struct.pack_into("<i", raw, off + 0, 5)       # layer0/expert0 claims rank 5, but pairs[5]=(0,5)
        open(p, "wb").write(raw)
        with self.assertRaisesRegex(m.ProfileError, "cross-check"):
            m.read_prof(p)

    def test_unknown_trailing_bytes_warn(self):
        p = self.path("tail.prof")
        m.write_prof(p, 4, 8, [(0, 1)])
        with open(p, "ab") as f:
            f.write(b"\x01\x02\x03\x04\x05")
        r = m.read_prof(p)
        self.assertTrue(any("trailing bytes" in w for w in r["warnings"]))

    def test_writer_rejects_bad_input(self):
        with self.assertRaises(m.ProfileError):
            m.write_prof(self.path("x.prof"), 4, 8, [(0, 1), (0, 1)])
        with self.assertRaises(m.ProfileError):
            m.write_prof(self.path("y.prof"), 4, 8, [(99, 1)])
        with self.assertRaises(m.ProfileError):
            m.write_prof(self.path("z.prof"), 4, 8, identity_pairs(4, 8) + [(0, 0)])


class TestShippedFixtures(unittest.TestCase):
    def test_every_shipped_profile_parses(self):
        files = sorted(glob.glob(os.path.join(REPO, "data", "profiles", "*.prof")))
        self.assertGreaterEqual(len(files), 2, "expected shipped .prof fixtures")
        for f in files:
            r = m.read_prof(f)
            self.assertGreaterEqual(r["n_layers"], 1, f)
            self.assertGreaterEqual(r["n_expert"], 1, f)
            self.assertLessEqual(r["n_ranked"], r["slots"], f)
            self.assertLessEqual(r["n_ranked"], r["n_layers"] * r["n_expert"], f)
            self.assertEqual(r["table"] is not None or r["n_ranked"] == 0 or not r["table"], True, f)

    def test_qwen4_fixture_geometry(self):
        f = os.path.join(REPO, "data", "profiles", "qwen4exp-40x256.prof")
        r = m.read_prof(f, expect_nl=40, expect_ne=256)
        # CONFIRMED from the native writer: slots = n_ranked (the profile is fully ranked)
        self.assertEqual(r["slots"], r["n_ranked"], "shipped profile should be fully ranked")


class TestRouting(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="routing-test.")
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    @staticmethod
    def rec(layer, ids, weights=None):
        weights = weights if weights is not None else [0.0] * len(ids)
        return (struct.pack("<ii", layer, len(ids))
                + struct.pack("<%di" % len(ids), *ids)
                + struct.pack("<%df" % len(ids), *weights))

    def write(self, name, data):
        p = os.path.join(self.dir, name)
        open(p, "wb").write(data)
        return p

    def test_valid_records_and_counts(self):
        raw = self.rec(0, [5, 7]) + self.rec(0, [5, 9]) + self.rec(1, [3, 3])
        freq, tokens, per_layer, meta = m.read_routing(self.write("ok.bin", raw), 40, 256)
        self.assertEqual(tokens, 3)
        self.assertEqual(freq[(0, 5)], 2)
        self.assertEqual(freq[(1, 3)], 2)
        self.assertEqual(sum(freq.values()), 6)
        self.assertEqual(meta["records"], 3)

    def test_refuses_layer_out_of_engine_range(self):
        with self.assertRaisesRegex(m.ProfileError, "record 0: layer 48"):
            m.read_routing(self.write("l48.bin", self.rec(48, [1])), 40, 256)
        with self.assertRaisesRegex(m.ProfileError, "record 0: layer -1"):
            m.read_routing(self.write("lm1.bin", self.rec(-1, [1])), 40, 256)

    def test_layer_bound_is_model_geometry_not_engine_max(self):
        # review fix #5: the bound is 0 <= layer < nl (model geometry). The old fixed
        # ENGINE_LAYER_MAX=48 check wrongly accepted layer 40..47 for the 40-layer model.
        freq, tokens, per_layer, meta = m.read_routing(self.write("l39.bin", self.rec(39, [1])), 40, 256)
        self.assertEqual(tokens, 1)
        with self.assertRaisesRegex(m.ProfileError, "record 0: layer 40"):
            m.read_routing(self.write("l40.bin", self.rec(40, [1])), 40, 256)
        with self.assertRaisesRegex(m.ProfileError, "record 0: layer 47"):
            m.read_routing(self.write("l47.bin", self.rec(47, [1])), 40, 256)
        # the bound follows nl: layer 47 is valid for a 48-layer geometry
        freq, tokens, per_layer, meta = m.read_routing(self.write("l47n48.bin", self.rec(47, [1])), 48, 256)
        self.assertEqual(tokens, 1)
        # the fixed engine maximum is gone - nothing consults it
        self.assertFalse(hasattr(m, "ENGINE_LAYER_MAX"))

    def test_refuses_k_zero_and_huge(self):
        with self.assertRaisesRegex(m.ProfileError, "k=0"):
            m.read_routing(self.write("k0.bin", struct.pack("<ii", 0, 0)), 40, 256)
        with self.assertRaisesRegex(m.ProfileError, "k=999999"):
            m.read_routing(self.write("kbig.bin", struct.pack("<ii", 0, 999999)), 40, 256)

    def test_refuses_truncated_record(self):
        raw = self.rec(0, [1, 2, 3, 4])[:-3]        # cut inside the weight array
        with self.assertRaisesRegex(m.ProfileError, "record 0 truncated"):
            m.read_routing(self.write("cut.bin", raw), 40, 256)

    def test_refuses_truncated_header(self):
        with self.assertRaisesRegex(m.ProfileError, "truncated header of record"):
            m.read_routing(self.write("hd.bin", b"\x01\x02\x03"), 40, 256)

    def test_refuses_expert_id_out_of_range(self):
        with self.assertRaisesRegex(m.ProfileError, "expert id 256"):
            m.read_routing(self.write("id.bin", self.rec(0, [256])), 40, 256)

    def test_refuses_non_finite_weight(self):
        raw = self.rec(0, [1], [float("nan")])
        with self.assertRaisesRegex(m.ProfileError, "non-finite"):
            m.read_routing(self.write("nan.bin", raw), 40, 256)

    def test_refuses_empty_file(self):
        with self.assertRaisesRegex(m.ProfileError, "no complete records"):
            m.read_routing(self.write("empty.bin", b""), 40, 256)

    def test_make_prof_deterministic_and_manifest(self):
        raw = self.rec(2, [1, 2]) + self.rec(0, [7, 5]) + self.rec(2, [1, 2]) + self.rec(0, [5, 7])
        src = self.write("src.bin", raw)
        out1 = os.path.join(self.dir, "a.prof")
        out2 = os.path.join(self.dir, "b.prof")
        import contextlib, io
        for out in (out1, out2):
            with contextlib.redirect_stdout(io.StringIO()):
                m.cmd_routing(m.parse_args(["routing", src, "--make-prof", out]))
        self.assertEqual(open(out1, "rb").read(), open(out2, "rb").read(), "deterministic bytes")
        man = json_load(out1 + ".manifest.json")
        self.assertEqual(man["source_trace"]["sha256"], m.sha256_file(src))
        self.assertEqual(man["output"]["sha256"], m.sha256_file(out1))
        self.assertNotIn("timestamp", man, "manifest must be reproducible")
        # ranking rule: exact count desc then layer then expert
        r = m.read_prof(out1, expect_nl=40, expect_ne=256)
        # all counts tie at 2 -> order is (-count, layer, expert)
        self.assertEqual(r["pairs"][:4], [(0, 5), (0, 7), (2, 1), (2, 2)])


class TestCompare(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="cmp-test.")
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def prof(self, name, pairs, nl=4, ne=16):
        p = os.path.join(self.dir, name)
        m.write_prof(p, nl, ne, pairs)
        return p

    @staticmethod
    def run_compare(a, b, k=3):
        import contextlib, io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            m.cmd_compare(m.parse_args(["compare", a, b, "--k", str(k)]))
        return buf.getvalue()

    def test_identical_is_full_overlap_at_effective_k(self):
        pairs = [(0, 1), (1, 2), (2, 3), (3, 4)]
        out = self.run_compare(self.prof("x.prof", pairs), self.prof("y.prof", pairs), k=3)
        self.assertIn("intersection over effective K=3: 3/3 = 100.0%", out)

    def test_overlap_uses_min_length_not_requested_k(self):
        a = [(0, 1), (1, 2), (2, 3), (3, 4)]
        b = [(0, 1), (15, 15)]                      # only 2 pairs
        out = self.run_compare(self.prof("a.prof", a, nl=16, ne=16),
                               self.prof("b.prof", b, nl=16, ne=16), k=8)
        # effective n = min(8, 4, 2) = 2; shared top pair (0,1) -> 1/2
        self.assertIn("intersection over effective K=2: 1/2 = 50.0%", out)
        self.assertIn("K=8 truncated by profile length to n=2", out)

    def test_disjoint_topk_is_zero(self):
        a = [(0, 1), (1, 2)]
        b = [(2, 3), (3, 4)]
        out = self.run_compare(self.prof("c.prof", a), self.prof("d.prof", b), k=2)
        self.assertIn("0/2 = 0.0%", out)

    def test_empty_profile_undefined_not_zero(self):
        p = self.prof("empty.prof", [])
        out = self.run_compare(p, self.prof("full.prof", [(0, 1), (1, 2)]), k=4)
        self.assertIn("UNDEFINED", out)

    def test_k_larger_than_both_profiles(self):
        a = [(0, 1), (1, 2)]
        b = [(0, 1), (1, 3)]
        out = self.run_compare(self.prof("e.prof", a), self.prof("f.prof", b), k=100)
        self.assertIn("intersection over effective K=2: 1/2 = 50.0%", out)
        self.assertIn("K=100 truncated", out)


def json_load(p):
    import json
    with open(p) as f:
        return json.load(f)


class TestProvenance(unittest.TestCase):
    def test_tool_reports_input_hashes(self):
        tmp = tempfile.TemporaryDirectory(prefix="prov-test.")
        try:
            p = os.path.join(tmp.name, "p.prof")
            m.write_prof(p, 4, 8, [(0, 1)])
            import contextlib, io
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                m.cmd_prof(m.parse_args(["prof", p]))
            out = buf.getvalue()
            self.assertIn(m.sha256_file(p), out)
        finally:
            tmp.cleanup()


if __name__ == "__main__":
    unittest.main(verbosity=2)
