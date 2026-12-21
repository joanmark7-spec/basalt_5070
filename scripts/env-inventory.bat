@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem ===========================================================================
rem env-inventory.bat - record the Windows test bench state (inventory only).
rem Never fails on a missing probe: every line says FOUND or NOT FOUND, so a
rem partial machine is visible, not silent. Exit 0 unless the output file
rem cannot be written (2). Companion of verify-model.ps1 / check-5070.bat.
rem ===========================================================================
set "OUTDIR=bench-results"
if not exist "%OUTDIR%" mkdir "%OUTDIR%" 2>nul
set "OUT=%OUTDIR%\env-inventory-%DATE:~-4%%DATE:~4,2%%DATE:~7,2%-%TIME:~0,2%%TIME:~3,2%%TIME:~6,2%.txt"
set "OUT=%OUT: =0%"
> "%OUT%" 2>nul
if not exist "%OUT%" (
    echo FATAL: cannot write "%OUT%" - run from the repo root or create bench-results\ manually.
    exit /b 2
)

call :LOG "=== basalt 5070 environment inventory ==="
call :LOG "generated: %DATE% %TIME%"
call :LOG "cwd: %CD%"
call :LOG "user: %USERNAME%  host: %COMPUTERNAME%"
call :LOG ""

call :LOG "--- OS / shell ---"
call :PROBE_CMD "windows version" ver
where powershell >nul 2>nul
if %ERRORLEVEL%==0 (call :LOG "powershell: FOUND - %ERRORLEVEL%" ) else (call :LOG "powershell: NOT FOUND")
where pwsh >nul 2>nul
if %ERRORLEVEL%==0 (call :LOG "pwsh: FOUND") else (call :LOG "pwsh: NOT FOUND (Windows PowerShell 5.1 will be used)")
where python >nul 2>nul
if %ERRORLEVEL%==0 (call :LOG "python: FOUND") else (call :LOG "python: NOT FOUND")

call :LOG ""
call :LOG "--- NVIDIA / CUDA (required for GPU runs) ---"
where nvidia-smi >nul 2>nul
if errorlevel 1 (
    call :LOG "nvidia-smi: NOT FOUND - no NVIDIA driver visible (GPU tests cannot run here)"
) else (
    call :LOG "nvidia-smi: FOUND"
    for /f "delims=" %%G in ('nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader 2^>nul') do call :LOG "gpu: %%G"
    nvidia-smi -L >nul 2>nul || call :LOG "nvidia-smi -L: returned nonzero"
)
where nvcc >nul 2>nul
if errorlevel 1 (
    call :LOG "nvcc: NOT FOUND - CUDA build not possible on this machine"
) else (
    call :LOG "nvcc: FOUND"
    call :PROBE_CMD "nvcc version" nvcc --version
)
if defined CUDA_PATH (call :LOG "CUDA_PATH: %CUDA_PATH%") else (call :LOG "CUDA_PATH: NOT SET")

call :LOG ""
call :LOG "--- hardware (via PowerShell CIM; locale-independent) ---"
where powershell >nul 2>nul
if errorlevel 1 (
    call :LOG "hardware probe: SKIPPED - powershell NOT FOUND"
) else (
    for /f "usebackq delims=" %%L in (`powershell -NoProfile -Command "$cs=Get-CimInstance Win32_ComputerSystem; $cpu=Get-CimInstance Win32_Processor; $os=Get-CimInstance Win32_OperatingSystem; 'ram_total_gb=' + [math]::Round($cs.TotalPhysicalMemory/1GB,1); 'cpu=' + $cpu.Name; 'os=' + $os.Caption + ' ' + $os.Version" 2^>nul`) do call :LOG "%%L"
)

call :LOG ""
call :LOG "--- toolchain ---"
call :PROBE_CMD "git" git --version
where g++ >nul 2>nul
if errorlevel 1 (call :LOG "g++: NOT FOUND") else (call :PROBE_CMD "g++" g++ --version)
where cmake >nul 2>nul
if errorlevel 1 (call :LOG "cmake: NOT FOUND") else (call :PROBE_CMD "cmake" cmake --version)

call :LOG ""
call :LOG "--- repo / artifacts ---"
where git >nul 2>nul
if errorlevel 1 (
    call :LOG "git: NOT FOUND - HEAD unknown"
) else (
    for /f "delims=" %%H in ('git rev-parse --short HEAD 2^>nul') do call :LOG "git HEAD: %%H"
    for /f "delims=" %%B in ('git rev-parse --abbrev-ref HEAD 2^>nul') do call :LOG "git branch: %%B"
)
set "MODEL=models\Swift-Qwen4-35B-A3B-NVFP4.basalt"
if exist "%MODEL%" (
    for %%F in ("%MODEL%") do call :LOG "model: FOUND %%~zF bytes  %MODEL%"
) else (
    call :LOG "model: NOT FOUND - %MODEL% (download required; see GPU_BENCHMARKS.md)"
)
for %%X in (bin\release\basalt-bench.exe bin\debug\basalt-bench.exe basalt-bench.exe) do (
    if exist "%%X" call :LOG "basalt-bench: FOUND %%X"
)
if not exist "bin\release\basalt-bench.exe" if not exist "bin\debug\basalt-bench.exe" if not exist "basalt-bench.exe" (
    call :LOG "basalt-bench: NOT FOUND in bin\release, bin\debug, or repo root"
)
if exist "presets\qwen4-5070.json" (call :LOG "preset: FOUND presets\qwen4-5070.json") else (call :LOG "preset: NOT FOUND presets\qwen4-5070.json")

call :LOG ""
call :LOG "=== inventory complete: %OUT% ==="
echo Wrote %OUT%
exit /b 0

:LOG
>> "%OUT%" echo %~1
echo %~1
exit /b 0

:PROBE_CMD
rem :PROBE_CMD "label" cmd args...  - log label + first output line, FOUND/NOT FOUND by errorlevel
set "LABEL=%~1"
shift
set "CMDLINE="
:PROBE_COLLECT
if "%~1"=="" goto PROBE_RUN
set "CMDLINE=%CMDLINE% %1"
shift
goto PROBE_COLLECT
:PROBE_RUN
set "ERRFLAG="
for /f "delims=" %%L in ('%CMDLINE% 2^>nul') do (
    if not defined ERRFLAG (
        call :LOG "%LABEL%: FOUND - %%L"
        set "ERRFLAG=1"
    )
)
if not defined ERRFLAG call :LOG "%LABEL%: NOT FOUND or no output (exit nonzero)"
exit /b 0
