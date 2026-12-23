@echo off
setlocal
chcp 65001 >nul
title windowsplus Build ^& Inject Patch

set "REPO_DIR=%~dp0"
if "%REPO_DIR:~-1%"=="\" set "REPO_DIR=%REPO_DIR:~0,-1%"
set "PS_SCRIPT=%REPO_DIR%\tools\install-patch.ps1"

if not exist "%PS_SCRIPT%" (
    echo [ERROR] Missing required script: %PS_SCRIPT%
    if /i not "%~1"=="--non-interactive" pause
    exit /b 1
)

set "PS_ARGS="
if /i "%~1"=="--non-interactive" set "PS_ARGS=-NonInteractive"

echo ============================================================
echo   windowsplus Build ^& Inject Frontend Window Patch
echo   Repo Dir: %REPO_DIR%
echo ============================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%
set "RC=%errorlevel%"

echo.
if not "%RC%"=="0" (
    echo [ERROR] Build/inject exited with code %RC%.
)
if /i not "%~1"=="--non-interactive" pause
exit /b %RC%
endlocal
