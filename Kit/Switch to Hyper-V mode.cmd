@echo off
rem Puts Hyper-V and virtualisation-based security (VBS) back the way they
rem were before "Switch to CML mode.cmd" first ran, then restarts the PC.
rem If that record is missing, it turns Hyper-V on and leaves VBS to Windows.

net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

set "DGKEY=HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard"
set "STATE=%ProgramData%\CMLLabKit\hyperv-before.txt"

echo Switching to Hyper-V mode: turning Hyper-V and VBS back on.
echo.

set "HLT=Auto"
set "VBS="
if not exist "%STATE%" goto nostate
rem This runs as administrator, so the saved file is only trusted if every
rem line is one "Switch to CML mode.cmd" could have written. Anything else is
rem ignored, so a planted file can't slip a command in.
findstr /v /r /i /x /c:"HLT=" /c:"HLT=Auto" /c:"HLT=Off" /c:"VBS=" /c:"VBS=0x[0-2]" /c:"VBS=[0-2]" "%STATE%" >nul
if not errorlevel 1 goto badstate
for /f "usebackq tokens=1,* delims==" %%a in ("%STATE%") do set "%%a=%%b"
echo Restoring the settings saved when you first switched to CML mode.
goto haveSettings

:badstate
echo The saved settings don't look like ones this kit wrote, so they were ignored
echo and Windows' usual settings are used instead.
goto haveSettings

:nostate
echo No saved settings were found, so Windows' usual settings are used.

:haveSettings
echo.

if "%HLT%"=="" (
    rem It wasn't set before, so remove it rather than guess.
    bcdedit /deletevalue {current} hypervisorlaunchtype >nul 2>&1
) else (
    bcdedit /set {current} hypervisorlaunchtype %HLT%
    if errorlevel 1 goto failed
)

if "%VBS%"=="" (
    reg delete "%DGKEY%" /v EnableVirtualizationBasedSecurity /f >nul 2>&1
) else (
    reg add "%DGKEY%" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d %VBS% /f
    if errorlevel 1 goto failed
)

if exist "%STATE%" del "%STATE%"

echo.
echo Done. The CML VM will not start in VMware until you run "Switch to CML mode.cmd".
rem "choice" rather than "pause": pause takes any key, even the Alt of Alt+F4,
rem so there was no way to close the window without restarting.
echo Restart now? Save your work first. Type Y to restart, or N to restart later.
echo You can also close this window to restart later.
choice /c YN /n
if errorlevel 2 (
    echo Not restarting. Hyper-V mode starts after your next restart.
    echo Press any key to close this window.
    pause >nul
    exit /b 0
)
shutdown /r /t 5 /c "Restarting into Hyper-V mode"
exit /b

:failed
echo.
echo Something went wrong, so nothing will restart. Press any key to close.
pause >nul
exit /b 1
