@echo off
setlocal EnableExtensions
title Xiaomi Focus Pen Pro - One-click Unpair and Repair

rem ---- Elevate to Administrator -------------------------------------------------
fltmc >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator privileges...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    if errorlevel 1 (
        echo.
        echo ERROR: Could not elevate. Right-click this file and choose "Run as administrator".
        echo.
        pause
    )
    exit /b
)

rem ---- Locate the repair script next to this CMD ---------------------------------
set "SCRIPT_DIR=%~dp0"
set "REPAIR_PS1=%SCRIPT_DIR%PianoPenRepair.ps1"
if not exist "%REPAIR_PS1%" (
    echo.
    echo ERROR: PianoPenRepair.ps1 was not found in the same folder as this file.
    echo Keep Repair-Pen-OneClick.cmd and PianoPenRepair.ps1 together.
    echo.
    pause
    exit /b 1
)

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

echo ============================================================
echo  Xiaomi Focus Pen Pro - one-click unpair and repair
echo ============================================================
echo.
echo This tool will:
echo   1. Remove ONLY the saved BLE pairing of Xiaomi Focus Pen Pro.
echo   2. Ask you to attach the pen to the magnetic charging area.
echo   3. Re-pair the pen and bind the new HID node to oem64.inf.
echo.
echo Bluetooth keyboard and other devices are NOT removed.
echo If the pen is working normally, close this window now.
echo.

echo [1/2] Removing the old pen pairing...
echo.
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%REPAIR_PS1%" -Mode ResetPairing -Force
if not "%ERRORLEVEL%"=="0" goto :failed

echo.
echo Waiting for the Bluetooth state to settle...
timeout /t 3 /nobreak >nul
echo.
echo [2/2] Re-pairing and installing the Xiaomi HID driver.
echo.
echo Attach the pen HORIZONTALLY to the magnetic charging area now.
echo Keep it attached and do not move it until the repair finishes.
echo Press any key ONLY after the pen is attached and held in place.
echo.
pause
echo.
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%REPAIR_PS1%" -Mode FullRepair -Force
if not "%ERRORLEVEL%"=="0" goto :failed

echo.
echo ============================================================
echo  SUCCESS
echo  Old pairing removed, pen re-paired, Xiaomi driver bound.
echo ============================================================
echo.
echo Detach the pen and test writing and hovering.
echo If the pen still disconnects, reboot Windows once, attach the pen,
echo and run this file again.
echo.
pause
exit /b 0

:failed
echo.
echo ============================================================
echo  FAILED - the repair did not complete
echo ============================================================
echo.
echo Read the error message above.
echo Do not run this repair repeatedly in a loop.
echo If the old pairing is still unstable, reboot Windows once, attach
echo the pen, then run this file again.
echo.
pause
exit /b 1
