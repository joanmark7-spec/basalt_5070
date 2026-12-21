// tools/tests/native_profile_harness.cpp - native round-trip oracle for the .prof format.
//
// profile_funcs.inc is a VERBATIM extract of src/core/expert_cache.cpp (read_expert_profile,
// rank_learned_profile, write_expert_profile) produced by tools/tests/extract_profile_funcs.sh -
// the real C++ reader/writer, compiled without the CUDA toolkit (those functions are std-only).
// The only substitutes are FileRange/read_range: a minimal whole-file reader with the same
// signature the extracted code calls (the real one lives in src/core/model_file.cpp and pulls
// platform I/O this harness does not need).
//
// Modes:
//   --selftest            refuse-the-corrupt-cases checks + a write/read round trip (L=3,E=4)
//   --write PATH L E      write the identity ranking (pairs in index order) with the native writer
//   --read PATH L E       read PATH with the native reader; print "OK slots=.. n=.." or fail
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <string>
#include <vector>
#include <fstream>
#include <limits>
#include <utility>
#include <algorithm>
#include <climits>
#include <filesystem>

namespace basalt::core {

struct FileRange {
    std::string path;
    uint64_t off = 0;
    uint64_t bytes = 0;  // 0 = to the end
    FileRange() = default;
    explicit FileRange(std::string p) : path(std::move(p)) {}
    FileRange(std::string p, uint64_t o, uint64_t b) : path(std::move(p)), off(o), bytes(b) {}
};

bool read_range(const FileRange& r, std::vector<uint8_t>& out, std::string& err) {
    std::ifstream f(r.path, std::ios::binary);
    if (!f) {
        err = "cannot open " + r.path;
        return false;
    }
    f.seekg(0, std::ios::end);
    const auto sz = static_cast<uint64_t>(f.tellg());
    uint64_t n = r.bytes == 0 ? (sz > r.off ? sz - r.off : 0) : r.bytes;
    if (r.off > sz || (r.bytes && r.off + r.bytes > sz)) {
        err = "range outside the file";
        return false;
    }
    f.seekg(static_cast<std::streamoff>(r.off));
    out.resize(static_cast<size_t>(n));
    if (n && !f.read(reinterpret_cast<char*>(out.data()), static_cast<std::streamsize>(n))) {
        err = "short read";
        return false;
    }
    return true;
}

#include "profile_funcs.inc"

}  // namespace basalt::core

namespace {
int fails = 0;
void check(bool ok, const char* what) {
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++fails;
    }
}
}  // namespace

int main(int argc, char** argv) {
    using Pair = std::pair<int32_t, int32_t>;
    using basalt::core::FileRange;
    using basalt::core::read_expert_profile;
    using basalt::core::write_expert_profile;
    if (argc >= 2 && std::string(argv[1]) == "--selftest") {
        const int64_t L = 3, E = 4;  // 12 pairs, index = layer * 4 + expert - as the native test
        std::vector<Pair> r;
        for (int64_t l = 0; l < L; ++l)
            for (int64_t e = 0; e < E; ++e) r.emplace_back((int32_t) l, (int32_t) e);
        const auto dir = std::filesystem::temp_directory_path() / "native_profile_harness";
        std::filesystem::create_directories(dir);
        const std::string p = (dir / "identity.bin").string();
        std::string err;
        check(write_expert_profile(p, L, E, r, err), "identity written");
        check(!std::filesystem::exists(p + ".tmp"), "no .tmp left behind (atomic rename)");
        std::vector<Pair> back;
        int64_t slots = 0;
        check(read_expert_profile(FileRange(p), L, E, back, slots, err) && back == r && slots == 12,
              "read back equal, slots = n_ranked");
        check(!write_expert_profile(p, L, E, {{3, 0}}, err), "out-of-range pair refused");
        check(!write_expert_profile(p, L, E, {{1, 2}, {1, 2}}, err), "duplicate pair refused");
        check(read_expert_profile(FileRange(p), L, E, back, slots, err) && back == r,
              "refused save keeps the previous file");
        // corrupt files: duplicates, n_ranked > n_layers*n_expert, bad geometry - all refused
        auto write_raw = [&](const std::string& q, const std::vector<uint32_t>& hdr,
                             const std::vector<Pair>& pairs) {
            std::FILE* f = std::fopen(q.c_str(), "wb");
            if (!f) return;
            for (uint32_t v : hdr) std::fwrite(&v, 4, 1, f);
            for (const auto& pr : pairs) {
                uint16_t v[2] = {(uint16_t) pr.first, (uint16_t) pr.second};
                std::fwrite(v, 2, 2, f);
            }
            std::fclose(f);
        };
        const std::string dup = (dir / "dup.bin").string();
        write_raw(dup, {1u, 3u, 4u, 2u, 2u}, {{1, 2}, {1, 2}});
        check(!read_expert_profile(FileRange(dup), L, E, back, slots, err), "duplicate refused");
        const std::string over = (dir / "over.bin").string();
        write_raw(over, {1u, 3u, 4u, 13u, 13u}, std::vector<Pair>(13, {0, 0}));
        check(!read_expert_profile(FileRange(over), L, E, back, slots, err),
              "n_ranked > n_layers*n_expert refused");
        check(!read_expert_profile(FileRange(p), 0, E, back, slots, err), "bad geometry refused");
        std::filesystem::remove_all(dir);
        if (fails == 0) std::puts("native_profile_harness selftest: OK");
        return fails == 0 ? 0 : 1;
    }
    if (argc == 5 && std::string(argv[1]) == "--write") {
        const int64_t L = std::atoll(argv[3]), E = std::atoll(argv[4]);
        std::vector<Pair> r;
        for (int64_t l = 0; l < L; ++l)
            for (int64_t e = 0; e < E; ++e) r.emplace_back((int32_t) l, (int32_t) e);
        std::string err;
        if (!write_expert_profile(argv[2], L, E, r, err)) {
            std::fprintf(stderr, "write failed: %s\n", err.c_str());
            return 1;
        }
        std::printf("wrote %lldx%lld identity ranking (%lld pairs)\n", (long long) L, (long long) E,
                    (long long) r.size());
        return 0;
    }
    if (argc == 5 && std::string(argv[1]) == "--read") {
        const int64_t L = std::atoll(argv[3]), E = std::atoll(argv[4]);
        std::vector<Pair> back;
        int64_t slots = 0;
        std::string err;
        if (!read_expert_profile(FileRange(argv[2]), L, E, back, slots, err)) {
            std::fprintf(stderr, "read refused: %s\n", err.c_str());
            return 1;
        }
        std::printf("OK slots=%lld n=%lld first=%d,%d\n", (long long) slots,
                    (long long) back.size(), back.empty() ? -1 : back[0].first,
                    back.empty() ? -1 : back[0].second);
        return 0;
    }
    std::fprintf(stderr, "usage: %s --selftest | --write PATH L E | --read PATH L E\n", argv[0]);
    return 2;
}
