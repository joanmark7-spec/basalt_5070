@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem ===========================================================================
rem check-5070.bat - preflight gate before scripts\bench-5070.bat.
rem Every probe prints FOUND / NOT FOUND / WARN - nothing is assumed. Exit 0 =
rem ready to run the benchmark, 1 = not ready (fix printed), 2 = usage.
rem Does NOT verify the model SHA-256 (that resumes after the download); it
rem checks presence + a size sanity floor only. Use verify-model.ps1 for SHA.
rem ===========================================================================
set "FAIL=0"

echo === check-5070 preflight ===

rem -- model pack: present and plausibly complete --------------------------
set "MODEL=models\Swift-Qwen4-35B-A3B-NVFP4.basalt"
if not exist "%MODEL%" (
    echo model      : NOT FOUND  %MODEL%
    echo            : download the Swift NVFP4 pack into models\ first
    set "FAIL=1"
) else (
    for %%F in ("%MODEL%") do set "MSIZE=%%~zF"
    echo model      : FOUND  %MODEL%
    echo model size : !MSIZE! bytes
    rem floor = 25 GiB: catches a truncated/wrong file without inventing the
    rem exact pack size (32.02 GiB on the HF card, rounded - compare exact
    rem size/SHA with scripts\verify-model.ps1 when you have the official values)
    if !MSIZE! LSS 26843545600 (
        echo model size : FAIL - below the 25 GiB sanity floor; download looks truncated or wrong
        set "FAIL=1"
    ) else (
        echo model size : OK - at or above the 25 GiB sanity floor
    )
)

rem -- preset ---------------------------------------------------------------
if exist "presets\qwen4-5070.json" (
    echo preset     : FOUND  presets\qwen4-5070.json
) else (
    echo preset     : NOT FOUND  presets\qwen4-5070.json
    set "FAIL=1"
)

rem -- engine binary --------------------------------------------------------
set "BENCH="
if exist "bin\release\basalt-bench.exe" set "BENCH=bin\release\basalt-bench.exe"
if defined BENCH goto BENCH_OK
if exist "bin\debug\basalt-bench.exe" set "BENCH=bin\debug\basalt-bench.exe"
if defined BENCH goto BENCH_OK
if exist "basalt-bench.exe" set "BENCH=basalt-bench.exe"
if defined BENCH goto BENCH_OK
echo basalt-bench: NOT FOUND (bin\release, bin\debug, repo root) - build first: cmake --build build --config Release
set "FAIL=1"
goto BENCH_DONE
:BENCH_OK
echo basalt-bench: FOUND  %BENCH%
:BENCH_DONE

rem -- GPU driver -----------------------------------------------------------
where nvidia-smi >nul 2>nul
if errorlevel 1 (
    echo nvidia-smi : NOT FOUND - no NVIDIA driver; GPU benchmarks cannot run
    set "FAIL=1"
) else (
    set "GPUWARN="
    for /f "delims=" %%G in ('nvidia-smi --query-gpu=name --format=csv,noheader 2^>nul') do (
        echo gpu        : FOUND  %%G
        echo %%G | findstr /i /c:"5070" >nul || (
            echo gpu        : WARN - name does not contain "5070"; expected RTX 5070 on this bench
        )
    )
    for /f "delims=" %%G in ('nvidia-smi --query-gpu=memory.total --format=csv,noheader 2^>nul') do echo gpu vram   : %%G
)

echo.
if "%FAIL%"=="0" (
    echo RESULT: READY - run scripts\bench-5070.bat [preset]
    exit /b 0
)
echo RESULT: NOT READY - fix the items above, then re-run
exit /b 1
