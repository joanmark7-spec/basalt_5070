# tools/cpu-verify/CMakeLists.txt - standalone verification of the CPU kernel library WITHOUT CUDA.
#
# The main build requires `project(... LANGUAGES C CXX CUDA)` and sm_120; this harness compiles just the
# host-side pieces (platform, ggml_quants, kernels_cpu) and the CPU parity tests, so changes to the CPU
# kernels, the ISA gating (BASALT_CPU_NO_AVX512) and the dispatch can be built and RUN on any x86-64
# machine - no GPU, no nvcc.
#
# Source lists mirror cmake/cpu_prefill_libs.cmake and cmake/platform.cmake. When those change, sync here.
# Usage:  cmake -S tools/cpu-verify -B build/cpu-verify [-DBASALT_CPU_NO_AVX512=ON] && cmake --build build/cpu-verify -j && ctest --test-dir build/cpu-verify -L cpu --output-on-failure
cmake_minimum_required(VERSION 3.24)
project(basalt-cpu-verify C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(BASALT_CPU_NO_AVX512 "Build without the AVX-512 kernel TUs (target: AVX2-only CPUs such as the i5-14600KF)" OFF)
option(BUILD_TESTING "Build the CPU tests" ON)

set(BASALT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../..")

# ---- ISA flags, from the root CMakeLists.txt ----
if(MSVC)
  set(_isa_avx512_flags "/arch:AVX512;-D__F16C__=1;-D__AVX512VNNI__=1;-D__AVX512VBMI__=1")
  set(_isa_avx2_flags "/arch:AVX2;-D__F16C__=1")
  set(_isa_avxvnni_flags "/arch:AVX2;-D__F16C__=1")
  set(_isa_avxvnniint8_flags "/arch:AVX2;-D__F16C__=1")
  set(_isa_avx1_flags "/arch:AVX")
else()
  set(_isa_avx512_flags "-mavx512f;-mavx512bw;-mavx512vl;-mavx512dq;-mavx512vnni;-mavx512vbmi;-mf16c;-mfma")
  set(_isa_avx2_flags "-mavx2;-mfma;-mf16c")
  set(_isa_avxvnni_flags "-mavx2;-mfma;-mf16c;-mavxvnni;-mbmi2")
  # -mno-avx512f keeps vpdpbssd on ymm under a global -march=native (see the root CMakeLists.txt)
  set(_isa_avxvnniint8_flags "-mavx2;-mfma;-mf16c;-mavxvnniint8;-mno-avx512f")
  set(_isa_avx1_flags "-mavx")
endif()

# ---- platform (host-only, from cmake/platform.cmake) ----
add_library(platform STATIC
  ${BASALT_ROOT}/src/platform/file.cpp ${BASALT_ROOT}/src/platform/memory.cpp
  ${BASALT_ROOT}/src/platform/memory_advise.cpp ${BASALT_ROOT}/src/platform/memory_available.cpp
  ${BASALT_ROOT}/src/platform/direct_file.cpp ${BASALT_ROOT}/src/platform/process.cpp
  ${BASALT_ROOT}/src/platform/mapped_file.cpp ${BASALT_ROOT}/src/platform/cpu.cpp
  ${BASALT_ROOT}/src/platform/system.cpp ${BASALT_ROOT}/src/platform/dynlib.cpp
  ${BASALT_ROOT}/src/platform/shared_memory.cpp)
target_include_directories(platform PUBLIC ${BASALT_ROOT}/include ${BASALT_ROOT}/src)
target_link_libraries(platform PUBLIC ${CMAKE_DL_LIBS})
find_package(Threads REQUIRED)

# ---- ggml_quants (from cmake/cpu_prefill_libs.cmake) ----
add_library(ggml_quants STATIC ${BASALT_ROOT}/src/kernels/cpu/ggml/ggml_quants.c)
target_include_directories(ggml_quants PUBLIC ${BASALT_ROOT}/include PRIVATE ${BASALT_ROOT}/src/kernels/cpu/ggml)
set_target_properties(ggml_quants PROPERTIES C_STANDARD 11 C_EXTENSIONS ON POSITION_INDEPENDENT_CODE ON)
target_compile_options(ggml_quants PRIVATE $<$<C_COMPILER_ID:GNU,Clang>:-ffp-contract=off>)

# ---- ggml dot products, one build per ISA ----
foreach(_isa avx2 avx512)
  add_library(ggml_dots_${_isa} OBJECT ${BASALT_ROOT}/src/kernels/cpu/ggml/ggml_cpu_dots.c)
  target_include_directories(ggml_dots_${_isa} PRIVATE ${BASALT_ROOT}/include ${BASALT_ROOT}/src/kernels/cpu/ggml)
  target_compile_options(ggml_dots_${_isa} PRIVATE ${_isa_${_isa}_flags})
  target_compile_definitions(ggml_dots_${_isa} PRIVATE ggml_get_type_traits_cpu=ggml_get_type_traits_cpu_${_isa}
    ggml_vec_dot_mxfp8_q8_0_scalar=ggml_vec_dot_mxfp8_q8_0_scalar_${_isa}
    ggml_mxfp8_q8_0_prep=ggml_mxfp8_q8_0_prep_${_isa}
    ggml_mxfp8_q8_0_rows=ggml_mxfp8_q8_0_rows_${_isa})
  set_target_properties(ggml_dots_${_isa} PROPERTIES C_STANDARD 11 C_EXTENSIONS ON POSITION_INDEPENDENT_CODE ON)
endforeach()
if(BASALT_CPU_NO_AVX512)
  set_target_properties(ggml_dots_avx512 PROPERTIES EXCLUDE_FROM_ALL ON)
endif()

# ---- kernels_cpu (the source list from cmake/cpu_prefill_libs.cmake; sync on change) ----
set(_kcpu
  ${BASALT_ROOT}/src/kernels/cpu/expert.cpp
  ${BASALT_ROOT}/src/kernels/cpu/pool.cpp
  ${BASALT_ROOT}/src/kernels/cpu/cpu_quota.cpp
  ${BASALT_ROOT}/src/kernels/cpu/expert_layout.cpp
  ${BASALT_ROOT}/src/kernels/cpu/q2_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/q2_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/native_expert.cpp
  ${BASALT_ROOT}/src/kernels/cpu/iq_avx512.cpp
  ${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx512.cpp
  ${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2_dpbusd.cpp
  ${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx512.cpp
  ${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/iq_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/iq_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/iq1_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/iq1_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/kq_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/kq_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/kq_avx1.cpp
  ${BASALT_ROOT}/src/kernels/cpu/ggml/ggml_cpu_dispatch.cpp
  ${BASALT_ROOT}/src/kernels/cpu/exl3_cpu.cpp
  ${BASALT_ROOT}/src/kernels/cpu/exl3_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/exl3_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/exl3_avx512.cpp
  ${BASALT_ROOT}/src/kernels/cpu/stq_pair_cpu.cpp
  ${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx2.cpp
  ${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx2_vnni.cpp
  ${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx512.cpp)
add_library(kernels_cpu STATIC ${_kcpu})
target_include_directories(kernels_cpu PUBLIC ${BASALT_ROOT}/include ${BASALT_ROOT}/src)
target_sources(kernels_cpu PRIVATE $<TARGET_OBJECTS:ggml_dots_avx2>)
if(NOT BASALT_CPU_NO_AVX512)
  target_sources(kernels_cpu PRIVATE $<TARGET_OBJECTS:ggml_dots_avx512>)
endif()
target_link_libraries(kernels_cpu PUBLIC ggml_quants platform Threads::Threads)
if(BASALT_CPU_NO_AVX512)
  # the SHIPPED swap, the same file the main build includes from cmake/cpu_prefill_libs.cmake
  include(${BASALT_ROOT}/cmake/avx2_only.cmake)
  basalt_avx2_only_kernels_cpu()
endif()

# per-source ISA flags (mirrors cmake/cpu_prefill_libs.cmake)
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/expert.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/q2_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/q2_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
if(MSVC)
  set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")
else()
  set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags};-mbmi2")
endif()
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq1_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/iq1_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnniint8_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/nvfp4_avx2_dpbusd.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/mxfp4_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/kq_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/kq_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/kq_avx1.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx1_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/exl3_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/exl3_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/exl3_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx2.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx2_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx2_vnni.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avxvnni_flags}")
set_source_files_properties(${BASALT_ROOT}/src/kernels/cpu/stq_pair_avx512.cpp PROPERTIES COMPILE_OPTIONS "${_isa_avx512_flags}")

# ---- the CPU tests (from cmake/tests_prefill_cpu.cmake; GPU tests excluded) ----
if(BUILD_TESTING)
  enable_testing()
  function(cpu_verify_test name)
    add_executable(${name} ${ARGN})
    target_link_libraries(${name} PRIVATE kernels_cpu platform)
    add_test(NAME ${name} COMMAND ${name})
    set_tests_properties(${name} PROPERTIES LABELS cpu SKIP_RETURN_CODE 77 TIMEOUT 300)
  endfunction()

  cpu_verify_test(stq_pair1_parity ${BASALT_ROOT}/tests/kernels/stq_pair1_parity.cpp)
  cpu_verify_test(exl3_cpu_parity ${BASALT_ROOT}/tests/kernels/exl3_cpu_parity.cpp)
  cpu_verify_test(cpu_quota_test ${BASALT_ROOT}/tests/kernels/cpu/cpu_quota_test.cpp)
  cpu_verify_test(pool_affinity_test ${BASALT_ROOT}/tests/platform/affinity_linux_test.cpp)
  target_include_directories(pool_affinity_test PRIVATE ${BASALT_ROOT}/src/platform)
  cpu_verify_test(nvfp4_cpu_rows_test ${BASALT_ROOT}/tests/kernels/cpu/nvfp4_cpu_rows_test.cpp)
  cpu_verify_test(mxfp4_cpu_rows_test ${BASALT_ROOT}/tests/kernels/cpu/mxfp4_cpu_rows_test.cpp)
  cpu_verify_test(mxfp8_cpu_rows_test ${BASALT_ROOT}/tests/kernels/cpu/mxfp8_cpu_rows_test.cpp)
  cpu_verify_test(kq_cpu_rows_test ${BASALT_ROOT}/tests/kernels/cpu/kq_cpu_rows_test.cpp)
  cpu_verify_test(iq_avx2_test ${BASALT_ROOT}/tests/kernels/cpu/iq_avx2_test.cpp
                  ${BASALT_ROOT}/tests/kernels/cpu/iq_avx2_checks.cpp ${BASALT_ROOT}/tests/kernels/cpu/iq_avx2_rows.cpp)
  cpu_verify_test(iq1_avx2_test ${BASALT_ROOT}/tests/kernels/cpu/iq1_avx2_test.cpp)
  cpu_verify_test(iq_avx512_test ${BASALT_ROOT}/tests/kernels/cpu/iq_avx512_test.cpp)
  cpu_verify_test(router_dot_parity ${BASALT_ROOT}/tests/kernels/cpu/router_dot_parity.cpp)
  cpu_verify_test(pool_native_test ${BASALT_ROOT}/tests/kernels/cpu/pool_native_test.cpp)
endif()
