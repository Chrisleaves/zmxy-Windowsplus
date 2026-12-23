@echo off
setlocal
chcp 65001 >nul
title 4399 Zmxyol Project Tree & AppMove Tool

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"
set "PS_SCRIPT=%SCRIPT_DIR%\zmxyol_tool.ps1"

if not exist "%PS_SCRIPT%" (
    echo [ERROR] Missing required script: %PS_SCRIPT%
    echo.
    pause
    exit /b 1
)

if not "%~1"=="" (
    net session >nul 2>&1
    if errorlevel 1 (
        echo [ERROR] Please right-click this file and select "Run as administrator".
        echo.
        pause
        exit /b 1
    )
    set "ZMXYOL_ROOT_ARG=%~1"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Mode Migrate -ScriptDir "%SCRIPT_DIR%"
    echo.
    pause
    exit /b %errorlevel%
)

:menu
echo ============================================================
echo   4399 Zmxyol Project Tree ^& AppMove Tool
echo   Script Dir: %SCRIPT_DIR%
echo ============================================================
echo   [1] Init project tree (zmxyol\app + plugin\windowsplus)
echo       + Migrate game + Clean default install remnants [Admin]
echo   [2] Cleanup default install remnants only           [Admin]
echo   [3] Check project tree ^& system status          [Read-only]
echo   [4] Dry-run preview (no changes made)           [Read-only]
echo   [0] Exit
echo ============================================================
set "CHOICE="
set /p "CHOICE=Select [1/2/3/4/0] (default 1): "
if "%CHOICE%"=="" set "CHOICE=1"
set "CHOICE=%CHOICE: =%"

if "%CHOICE%"=="0" exit /b 0

if "%CHOICE%"=="3" (
    echo.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Mode Check -ScriptDir "%SCRIPT_DIR%"
    echo.
    pause
    exit /b %errorlevel%
)

if "%CHOICE%"=="4" (
    echo.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Mode Migrate -ScriptDir "%SCRIPT_DIR%" -DryRun
    echo.
    pause
    exit /b %errorlevel%
)

if "%CHOICE%"=="1" (
    net session >nul 2>&1
    if errorlevel 1 (
        echo.
        echo [ERROR] Option 1 requires Administrator rights.
        echo         Please right-click this file and select "Run as administrator".
        echo.
        pause
        exit /b 1
    )
    echo.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Mode Migrate -ScriptDir "%SCRIPT_DIR%"
    echo.
    pause
    exit /b %errorlevel%
)

if "%CHOICE%"=="2" (
    net session >nul 2>&1
    if errorlevel 1 (
        echo.
        echo [ERROR] Option 2 requires Administrator rights.
        echo         Please right-click this file and select "Run as administrator".
        echo.
        pause
        exit /b 1
    )
    echo.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Mode Cleanup -ScriptDir "%SCRIPT_DIR%"
    echo.
    pause
    exit /b %errorlevel%
)

echo [WARN] Invalid input: %CHOICE%
echo.
goto menu
endlocal
