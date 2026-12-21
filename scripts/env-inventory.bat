@echo off
REM scripts\env-inventory.bat - Stage 1: environment inventory for the Swift NVFP4 target.
REM Run on the target PC. Writes bench-results\env-inventory-<timestamp>.txt. No model required.
REM Every line is best-effort: a missing tool is reported, not an error.
setlocal enabledelayedexpansion
cd /d "%~dp0.."
set OUTDIR=bench-results
if not exist "%OUTDIR%" mkdir "%OUTDIR%"
for /f "tokens=1-3 delims=/ " %%a in ('date /t') do set D=%%a%%b%%c
for /f "tokens=1-2 delims=: " %%a in ('time /t') do set T=%%a%%b
set OUT=%OUTDIR%\env-inventory-%D%-%T%.txt
echo === Basalt env inventory %DATE% %TIME% === > "%OUT%"
echo. >> "%OUT%"

echo [OS] >> "%OUT%"
ver >> "%OUT%"
powershell -NoProfile -Command "(Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber,OSArchitecture | Format-List | Out-String).Trim()" >> "%OUT%" 2>&1

echo [CPU] >> "%OUT%"
powershell -NoProfile -Command "$c=Get-CimInstance Win32_Processor; 'Name: '+$c.Name; 'Cores: '+$c.NumberOfCores+'  Logical: '+$c.NumberOfLogicalProcessors" >> "%OUT%" 2>&1
powershell -NoProfile -Command "$f=(Get-CimInstance Win32_Processor).NumberOfLogicalProcessors; 'AVX2/AVX-512 flags: see WMI; verify with coreinfo or nvidia-smi not applicable'" >> "%OUT%" 2>&1

echo [RAM] >> "%OUT%"
powershell -NoProfile -Command "$os=Get-CimInstance Win32_OperatingSystem; 'Total: {0:N1} GB  Free: {1:N1} GB' -f ($os.TotalVisibleMemorySize/1MB),($os.FreePhysicalMemory/1MB)" >> "%OUT%" 2>&1

echo [GPU / driver] >> "%OUT%"
where nvidia-smi >nul 2>nul && (nvidia-smi --query-gpu=name,driver_version,memory.total,compute_cap --format=csv >> "%OUT%" 2>&1) || echo nvidia-smi NOT FOUND >> "%OUT%"
nvidia-smi >> "%OUT%" 2>&1

echo [CUDA toolkit] >> "%OUT%"
echo CUDA_PATH=%CUDA_PATH% >> "%OUT%"
if exist "D:\LLM\CUDA\bin\nvcc.exe" (echo found: D:\LLM\CUDA\bin\nvcc.exe >> "%OUT%") else (echo NOT FOUND: D:\LLM\CUDA\bin\nvcc.exe >> "%OUT%")
where nvcc >nul 2>nul && (nvcc --version >> "%OUT%" 2>&1) || echo nvcc NOT on PATH >> "%OUT%"

echo [MSVC] >> "%OUT%"
set VSWHERE="%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if exist %VSWHERE% (
  %VSWHERE% -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath >> "%OUT%"
  %VSWHERE% -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property catalog_productLineVersion >> "%OUT%"
) else echo vswhere NOT FOUND >> "%OUT%"

echo [Build tools] >> "%OUT%"
where cmake >nul 2>nul && (cmake --version >> "%OUT%" 2>&1) || echo cmake NOT FOUND >> "%OUT%"
where ninja >nul 2>nul && (ninja --version >> "%OUT%" 2>&1) || echo ninja NOT FOUND >> "%OUT%"
where python >nul 2>nul && (python --version >> "%OUT%" 2>&1) || echo python NOT FOUND >> "%OUT%"

echo [Profilers] >> "%OUT%"
where nsys >nul 2>nul && (nsys --version >> "%OUT%" 2>&1) || echo nsys NOT AVAILABLE >> "%OUT%"
where ncu >nul 2>nul && (ncu --version >> "%OUT%" 2>&1) || echo ncu NOT AVAILABLE >> "%OUT%"

echo [Disk] >> "%OUT%"
powershell -NoProfile -Command "Get-PhysicalDisk | Select-Object FriendlyModel,MediaType,@{n='SizeGB';e={[math]::Round($_.Size/1GB)}} | Format-Table -AutoSize | Out-String" >> "%OUT%" 2>&1

echo [Repository] >> "%OUT%"
where git >nul 2>nul && (
  git status --short >> "%OUT%" 2>&1
  git branch --show-current >> "%OUT%" 2>&1
  git log --oneline -5 >> "%OUT%" 2>&1
  git remote -v >> "%OUT%" 2>&1
) else echo git NOT FOUND >> "%OUT%"

echo [Model file] >> "%OUT%"
if exist "models\Swift-Qwen4-35B-A3B-NVFP4.basalt" (
  powershell -NoProfile -Command "$f=Get-Item 'models\Swift-Qwen4-35B-A3B-NVFP4.basalt'; 'FOUND: '+$f.Name+'  bytes='+$f.Length+'  ('+[math]::Round($f.Length/1GB,2)+' GB)' >> '%OUT%'"
  echo SHA-256: run scripts\verify-model.ps1 (USER VERIFICATION PENDING) >> "%OUT%"
) else (
  echo NOT PRESENT: models\Swift-Qwen4-35B-A3B-NVFP4.basalt - model measurements BLOCKED >> "%OUT%"
)

echo. >> "%OUT%"
echo Wrote %OUT%
type "%OUT%"
endlocal
