@echo off
rem stub-bench.bat - Windows argv recorder for bench-5070.bat tests.
rem One line per received argument (like stub-bench.sh). Honors:
rem   MOCK_INFO  - append-only audit file (required; otherwise this is a no-op)
rem   STUB_EXIT  - exit code to return (default 0)
setlocal EnableExtensions DisableDelayedExpansion
if not defined MOCK_INFO goto :run
>>"%MOCK_INFO%" echo ARGV_START
:dump
if "%~1"=="" goto :dump_done
>>"%MOCK_INFO%" echo ARGV %~1
shift
goto :dump
:dump_done
>>"%MOCK_INFO%" echo ARGV_END
:run
if not defined STUB_EXIT (
    exit /b 0
)
exit /b %STUB_EXIT%
