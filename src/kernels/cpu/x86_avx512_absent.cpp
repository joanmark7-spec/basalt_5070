// src/kernels/cpu/x86_avx512_absent.cpp - the AVX-512 kernels' names on an AVX2-only build
// (BASALT_CPU_NO_AVX512: the target is an AVX2 host such as the Core i5-14600KF, which has no AVX-512).
//
// The shared dispatch (native_expert.cpp, expert_layout.cpp, ggml_cpu_dispatch.cpp) names the AVX-512
// kernels behind run-time probes.  This build defines BASALT_CPU_NO_AVX512, and cpu_avx512_ok() answers
// false whatever the CPU says, so no kernel here is ever reached: the "supported" and "fits" questions
// answer false, and a kernel that is called anyway stops the engine by name rather than computing
// something.  This keeps the dispatch files the full build's text - the same bargain x86_absent.cpp
// makes for Arm64.  The signatures come from x86_absent.cpp, which stubs the same names for a build
// with no x86 kernels at all.
#include "basalt/kernels/cpu/exl3_cpu.hpp"
#include "basalt/kernels/cpu/expert.hpp"
#include "basalt/kernels/cpu/iq_avx2.hpp"
#include "basalt/kernels/cpu/iq1_avx2.hpp"
#include "basalt/kernels/cpu/iq_avx512.hpp"
#include "basalt/kernels/cpu/kq_avx2.hpp"
#include "basalt/kernels/cpu/mxfp4_avx512.hpp"
#include "basalt/kernels/cpu/nvfp4_avx2.hpp"
#include "basalt/kernels/cpu/nvfp4_avx512.hpp"
#include "basalt/ggml/ggml.h"
#include "basalt/log.hpp"

#include <cstdlib>

namespace basalt::kernels::cpu {
namespace {

[[noreturn]] void absent(const char* name) {
    basalt::log::error("basalt", "the x86 AVX-512 CPU kernel %s was called on an AVX2-only build", name);
    std::abort();
}

}  // namespace

bool iq512_supported(int) noexcept { return false; }

bool iq_exact_512_supported(int) noexcept { return false; }

bool iq1s_512_fits(int) noexcept { return false; }

bool nvfp4_512_fits(int, int) noexcept { return false; }

bool mxfp4_512_fits(int, int) noexcept { return false; }

void quantize_q8_K_avx512(const float*, void*, int64_t) { absent("quantize_q8_K_avx512"); }

void iq512_gu_rows(int, const uint8_t*, size_t, size_t, int, const void* const*, int, float* const*, int, int) {
    absent("iq512_gu_rows");
}

void iq512_rows(int, const uint8_t*, size_t, int, const void* const*, int, float* const*, int, int) { absent("iq512_rows"); }

void iq1s_512_gu_rows(const uint8_t*, size_t, size_t, int, float, float, bool, float, const void* const*, int, float* const*,
                      int, int) {
    absent("iq1s_512_gu_rows");
}

void iq1s_512_rows(const uint8_t*, size_t, int, const void* const*, int, float* const*, int, int) { absent("iq1s_512_rows"); }

void iq_exact_512_gu_rows(int, const uint8_t*, size_t, size_t, int, float, float, bool, float, const void* const*, int,
                          float* const*, int, int) {
    absent("iq_exact_512_gu_rows");
}

void iq_exact_512_rows(int, const uint8_t*, size_t, int, const void* const*, int, float* const*, int, int) {
    absent("iq_exact_512_rows");
}

void nvfp4_512_gu_rows(const uint8_t*, size_t, size_t, int, float, float, const SwiGlu&, const void* const*, int, float* const*,
                       int, int) {
    absent("nvfp4_512_gu_rows");
}

void nvfp4_512_down_rows(const uint8_t*, size_t, int, float, const void* const*, int, float* const*, int, int) {
    absent("nvfp4_512_down_rows");
}

void mxfp4_512_gu_rows(const uint8_t*, size_t, size_t, int, const SwiGlu&, const void* const*, int, float* const*, int,
                       int) {
    absent("mxfp4_512_gu_rows");
}

void mxfp4_512_down_rows(const uint8_t*, size_t, int, const void* const*, int, float* const*, int, int) {
    absent("mxfp4_512_down_rows");
}

namespace exl3_detail {

void rows_avx512(int, const uint8_t*, int, const Exl3Act* const*, int, float* const*, int, int) { absent("exl3 rows_avx512"); }

void stq_rows_avx512(int, const uint8_t*, int, const Exl3Act* const*, int, float* const*, int, int) {
    absent("stq_rows_avx512");
}

}  // namespace exl3_detail

void q2_0_gguf_rows_multi(const uint8_t*, size_t, int, const ActQ* const*, int, float* const*, int, int) {
    absent("q2_0_gguf_rows_multi");
}

void act_quant_q8_1(const float*, int, ActQ&) { absent("act_quant_q8_1"); }

}  // namespace basalt::kernels::cpu

// The ggml dot products' AVX-512 build: referenced by ggml_cpu_dispatch.cpp behind cpu_avx512_ok(),
// which this build forces false.  See the file header.
extern "C" {
const ggml_type_traits_cpu* ggml_get_type_traits_cpu_avx512(ggml_type) {
    basalt::log::error("basalt", "ggml_get_type_traits_cpu_avx512 was called on an AVX2-only build");
    std::abort();
}
void ggml_mxfp8_q8_0_prep_avx512(int, const void*, float*) {
    basalt::log::error("basalt", "ggml_mxfp8_q8_0_prep_avx512 was called on an AVX2-only build");
    std::abort();
}
void ggml_mxfp8_q8_0_rows_avx512(int, const void*, size_t, const float* const*, int, float* const*, int, int) {
    basalt::log::error("basalt", "ggml_mxfp8_q8_0_rows_avx512 was called on an AVX2-only build");
    std::abort();
}
void ggml_vec_dot_mxfp8_q8_0_scalar_avx512(int, float*, const void*, const void*) {
    basalt::log::error("basalt", "ggml_vec_dot_mxfp8_q8_0_scalar_avx512 was called on an AVX2-only build");
    std::abort();
}
}
