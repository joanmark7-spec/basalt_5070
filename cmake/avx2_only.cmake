# cmake/avx2_only.cmake - what a BASALT_CPU_NO_AVX512 build changes in the targets the root CMakeLists.txt
# defines for x86-64.  Included by cmake/cpu_prefill_libs.cmake when the option is ON (Arm64 never: it has
# its own swap in cmake/arm64.cmake).
#
# The target is an AVX2-only host - the Core i5-14600KF and its class: AVX2 and AVX-VNNI, no AVX-512.  The
# dispatch already picks the AVX2 rungs there through cpu_avx512_ok(); this file takes the AVX-512
# translation units out of the build as well, so an AVX2-only machine neither compiles nor carries them.
# cpu_avx512_ok() answers false whatever the CPU says (the guard in src/kernels/cpu/expert_layout.cpp), so
# the dispatch - which is unchanged - never reaches the absent names in x86_avx512_absent.cpp.  On a CPU
# that does have AVX-512 the build therefore runs the AVX2 rungs: the option is for AVX2-only targets,
# not a way to disable AVX-512 on a CPU that has it.

# Removes from `target` every source whose path matches `regex` (generator expressions included).
# The same helper cmake/arm64.cmake defines; only one of the two files is ever included in a build.
if(NOT COMMAND basalt_drop_sources)
  function(basalt_drop_sources target regex)
    get_target_property(_src ${target} SOURCES)
    list(FILTER _src EXCLUDE REGEX "${regex}")
    set_property(TARGET ${target} PROPERTY SOURCES ${_src})
  endfunction()
endif()

# Captured at include time: the path to the source tree, for the absent stub's location.
set(_basalt_avx2_only_root "${CMAKE_CURRENT_LIST_DIR}/..")

# The AVX-512 i-quant rows' frozen-hash test drives those kernels directly (no run-time probe on the path
# that links them), so on this build it is neither built nor run.  DEFERRED to the end of the directory:
# like basalt_arm64_disable, the target and the test may not exist yet at the call site.
function(basalt_avx2_only_disable_tests)
  if(TARGET iq_avx512_test)
    set_target_properties(iq_avx512_test PROPERTIES EXCLUDE_FROM_ALL ON)
  endif()
  if(TEST iq_avx512_test)
    set_tests_properties(iq_avx512_test PROPERTIES DISABLED ON)
  endif()
endfunction()

# kernels_cpu: the AVX-512 TUs and the Q2_0 expert kernel (compiled with AVX-512 flags) out, the absent
# names in, and the definition the cpu_avx512_ok() guard reads.  The AVX2 / AVX-VNNI / AVX1 rungs, the
# scalar fallbacks and the probes stay exactly as the full build has them.  Every other ISA test probes
# and skips at run time, as it does on a real AVX2 host.
function(basalt_avx2_only_kernels_cpu)
  basalt_drop_sources(kernels_cpu "(_avx512\\.cpp$|/expert\\.cpp$|TARGET_OBJECTS:ggml_dots_avx512)")
  target_sources(kernels_cpu PRIVATE ${_basalt_avx2_only_root}/src/kernels/cpu/x86_avx512_absent.cpp)
  target_compile_definitions(kernels_cpu PUBLIC BASALT_CPU_NO_AVX512=1)
  if(TARGET ggml_dots_avx512)
    set_target_properties(ggml_dots_avx512 PROPERTIES EXCLUDE_FROM_ALL ON)
  endif()
  cmake_language(DEFER CALL basalt_avx2_only_disable_tests)
endfunction()
