@echo off
rem seppia offline launcher (Windows). All output goes to logs\seppia.log.
rem
rem   start-seppia.cmd "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\...-00001-of-00002.gguf"
rem
rem Optional settings (set before calling, or globally via System env vars):
rem   SEPPIA_HOST    bind address          (default 0.0.0.0)
rem   SEPPIA_PORT    port                  (default 8003)
rem   SEPPIA_CTX     context tokens|auto   (default 32768)
rem   SEPPIA_EXTRA   any extra seppia flags, e.g. --drafter mtp --quant kv=seal2
rem                  --vram-budget 12gb --api-key-file D:\seppia\api.key

setlocal EnableExtensions

if "%~1"=="" (
  echo usage: start-seppia.cmd ^<model.gguf ^| checkpoint dir^>
  echo.
  echo   set SEPPIA_EXTRA=--drafter mtp --quant kv=seal2
  echo   start-seppia.cmd "D:\models\Qwen4-35B-A3B\UD-IQ4_XS\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
  exit /b 2
)

set "ROOT=%~dp0"
set "EXE=%ROOT%bin\seppia.exe"
set "LOGDIR=%ROOT%logs"
set "LOGFILE=%LOGDIR%\seppia.log"

if not exist "%EXE%" (
  echo error: %EXE% not found - unzip the package first
  exit /b 2
)

if "%SEPPIA_HOST%"=="" set "SEPPIA_HOST=0.0.0.0"
if "%SEPPIA_PORT%"=="" set "SEPPIA_PORT=8003"
if "%SEPPIA_CTX%"=="" set "SEPPIA_CTX=32768"

if not exist "%LOGDIR%" mkdir "%LOGDIR%"
rem keep exactly one previous run for post-mortem
if exist "%LOGFILE%" move /y "%LOGFILE%" "%LOGDIR%\seppia.prev.log" >nul 2>&1

echo [%DATE% %TIME%] starting: "%EXE%" serve "%~1" --host %SEPPIA_HOST% --port %SEPPIA_PORT% --ctx %SEPPIA_CTX% %SEPPIA_EXTRA% >> "%LOGFILE%"
"%EXE%" serve "%~1" --host %SEPPIA_HOST% --port %SEPPIA_PORT% --ctx %SEPPIA_CTX% %SEPPIA_EXTRA% >> "%LOGFILE%" 2>&1
set "CODE=%ERRORLEVEL%"
echo [%DATE% %TIME%] exited with %CODE% >> "%LOGFILE%"
exit /b %CODE%
