@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem ===========================================================================
rem test-bench-bat.bat - Windows tests for scripts\bench-5070.bat.
rem There is no cmd.exe in the Linux review sandbox, so this suite is delivered
rem NOT RUN there and must be executed on the Windows bench:
rem
rem     cd /d D:\LLM\basalt_5070_review
rem     scripts\tests\test-bench-bat.bat
rem
rem It mirrors test-bench-sh.sh using stub-bench.bat (argv recorder, one line
rem per token) injected through the BENCH override - the same contract
rem bench-5070.sh already uses. Exit 0 = all passed.
rem ===========================================================================
set "REPO=%~dp0..\.."
pushd "%REPO%" || exit /b 2
set "PASS=0"
set "FAIL=0"
set "TMP=%TEMP%\bench-bat-test-%RANDOM%%RANDOM%"
mkdir "%TMP%" 2>nul
set "OLD_BENCH=%BENCH%"
set "OLD_OUT=%BENCH_OUT_ROOT%"
set "OLD_MOCK=%MOCK_INFO%"
set "OLD_EXIT=%STUB_EXIT%"
set "BENCH=%CD%\scripts\tests\stub-bench.bat"
set "BENCH_OUT_ROOT=%TMP%\out"
set "PACKDIR=%TMP%\dir with spaces"
mkdir "%PACKDIR%" 2>nul
> "%PACKDIR%\Swift pack copy.basalt" echo dummy model bytes for the existence check

echo == case 1: missing model - exit 1, names the Swift file, no output tree ==
set "PACK=%TMP%\no-such-model.basalt"
set "MOCK_INFO=%TMP%\argv1.txt"
set "STUB_EXIT=0"
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c1.log" 2>&1
set "RC1=!ERRORLEVEL!"
if "!RC1!"=="1" (call :OK "exit 1") else (call :BAD "exit 1, got !RC1!")
findstr /c:"Swift-Qwen4-35B-A3B-NVFP4" "%TMP%\c1.log" >nul && (call :OK "names Swift file") || (call :BAD "names Swift file")
if exist "%BENCH_OUT_ROOT%" (call :BAD "no output tree on missing model") else (call :OK "no output tree on missing model")
if exist "%MOCK_INFO%" (call :BAD "engine never invoked on missing model") else (call :OK "engine never invoked on missing model")

echo == case 2: PACK with spaces - one invocation, path as ONE argv token ==
set "PACK=%PACKDIR%\Swift pack copy.basalt"
set "MOCK_INFO=%TMP%\argv2.txt"
set "STUB_EXIT=0"
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c2.log" 2>&1
set "RC2=!ERRORLEVEL!"
if "!RC2!"=="0" (call :OK "exit 0") else (call :BAD "exit 0, got !RC2!")
if not exist "%MOCK_INFO%" (call :BAD "stub recorded argv") else (
    findstr /x /c:"ARGV %PACK%" "%MOCK_INFO%" >nul && (call :OK "model path is ONE argv token") || (call :BAD "model path is ONE argv token")
    rem review fix #1: PACK overrides the path only - preset parameters must still
    rem reach the engine (these tokens appear ONLY in BENCH_GLOBAL, never in run flags)
    findstr /x /c:"ARGV --max-context" "%MOCK_INFO%" >nul && findstr /x /c:"ARGV 131072" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset max-context") || (call :BAD "PACK keeps preset max-context")
    findstr /x /c:"ARGV --gpu" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset gpu") || (call :BAD "PACK keeps preset gpu")
    findstr /x /c:"ARGV --max-running" "%MOCK_INFO%" >nul && (call :OK "PACK keeps preset max-running") || (call :BAD "PACK keeps preset max-running")
    rem exactly one ARGV_START: one engine invocation (the matrix runs share one log tree;
    rem the stub is invoked once per run - count them)
    set "NSTART=0"
    for /f %%C in ('findstr /c:"ARGV_START" "%MOCK_INFO%" ^| find /c /v ""') do set "NSTART=%%C"
    if "!NSTART!"=="10" (call :OK "10 engine invocations (B1-B7 matrix)") else (call :BAD "10 engine invocations, got !NSTART!")
)
rem label tokens must never reach the engine (%* label-leak regression)
findstr /i /c:"LABEL" /c:":run" "%MOCK_INFO%" >nul && (call :BAD "no label leaked") || (call :OK "no label leaked")
rem review fixes: valid --pool-affinity value and B4 label
findstr /x /c:"p-cores" "%MOCK_INFO%" >nul && (call :OK "p-cores value passed") || (call :BAD "p-cores value passed")
findstr /x /c:"pcores" "%MOCK_INFO%" >nul && (call :BAD "invalid pcores absent") || (call :OK "invalid pcores absent")
rem the raw log records the selected model
findstr /c:"Swift pack copy.basalt" "%BENCH_OUT_ROOT%\*\bench-raw.log" >nul 2>nul && (call :OK "raw log records model") || (call :BAD "raw log records model")

echo == case 3: engine failure (STUB_EXIT=3) - nonzero exit, all 10 attempted ==
set "MOCK_INFO=%TMP%\argv3.txt"
set "STUB_EXIT=3"
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c3.log" 2>&1
set "RC3=!ERRORLEVEL!"
if not "!RC3!"=="0" (call :OK "nonzero exit on engine failure") else (call :BAD "nonzero exit on engine failure, got 0")
findstr /c:"DONE WITH FAILURES" "%TMP%\c3.log" >nul && (call :OK "prints failure summary") || (call :BAD "prints failure summary")
set "NSTART=0"
if exist "%MOCK_INFO%" for /f %%C in ('findstr /c:"ARGV_START" "%MOCK_INFO%" ^| find /c /v ""') do set "NSTART=%%C"
if "!NSTART!"=="10" (call :OK "all 10 runs attempted despite failures") else (call :BAD "all 10 runs attempted, got !NSTART!")

echo == case 4: missing engine - exit 1 with the build hint ==
set "BENCH=%TMP%\no-such-engine.exe"
set "MOCK_INFO=%TMP%\argv4.txt"
set "STUB_EXIT=0"
call "%CD%\scripts\bench-5070.bat" "%PACK%" >"%TMP%\c4.log" 2>&1
set "RC4=!ERRORLEVEL!"
if "!RC4!"=="1" (call :OK "exit 1") else (call :BAD "exit 1, got !RC4!")
findstr /c:"build first" "%TMP%\c4.log" >nul && (call :OK "prints build hint") || (call :BAD "prints build hint")

echo == case 5: preset mode reads the model path from qwen4-5070.json ==
set "BENCH=%CD%\scripts\tests\stub-bench.bat"
set "PACK="
set "MOCK_INFO=%TMP%\argv5.txt"
set "STUB_EXIT=0"
call "%CD%\scripts\bench-5070.bat" >"%TMP%\c5.log" 2>&1
set "RC5=!ERRORLEVEL!"
if "!RC5!"=="0" (call :OK "preset mode exit 0") else (call :BAD "preset mode exit 0, got !RC5!")
findstr /c:"could not read the model path" "%TMP%\c5.log" >nul && (call :BAD "preset parsed by powershell") || (call :OK "preset parsed by powershell")
findstr /c:"Swift-Qwen4-35B-A3B-NVFP4.basalt" "%TMP%\c5.log" >nul && (call :OK "model path printed from preset") || (call :BAD "model path printed from preset")
rem preset-mode model file may not exist on this checkout - if missing, the run
rem must fail with exit 1 naming it (identity still Swift), never fall back:
if exist "%CD%\models\Swift-Qwen4-35B-A3B-NVFP4.basalt" (
    if "!RC5!"=="0" (call :OK "with a present model, preset mode runs") else (call :BAD "with a present model, preset mode runs")
) else (
    if "!RC5!"=="1" (call :OK "without the model, preset mode exits 1 naming it") else (call :BAD "without the model, preset mode exits 1")
)

rem ---- restore environment --------------------------------------------------
if defined OLD_BENCH (set "BENCH=%OLD_BENCH%") else (set "BENCH=")
if defined OLD_OUT (set "BENCH_OUT_ROOT=%OLD_OUT%") else (set "BENCH_OUT_ROOT=")
if defined OLD_MOCK (set "MOCK_INFO=%OLD_MOCK%") else (set "MOCK_INFO=")
if defined OLD_EXIT (set "STUB_EXIT=%OLD_EXIT%") else (set "STUB_EXIT=")
set "PACK="
rd /s /q "%TMP%" 2>nul

echo.
echo test-bench-bat: !PASS! passed, !FAIL! failed
popd
if !FAIL! GTR 0 (exit /b 1)
exit /b 0

:OK
set /a PASS+=1
echo   PASS: %~1
exit /b 0
:BAD
set /a FAIL+=1
echo   FAIL: %~1
exit /b 0
