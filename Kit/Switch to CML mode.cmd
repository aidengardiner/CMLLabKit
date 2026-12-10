@echo off
rem Turns Hyper-V and virtualisation-based security (VBS) off so VMware can
rem give the CML VM nested virtualisation, then restarts the PC.
rem The first time, it saves how both were set, so that
rem "Switch to Hyper-V mode.cmd" can put them back exactly.
rem New-CmlLab.ps1 runs it with "norestart": then it never restarts, and
rem leaves the restart to you.

set "NORESTART="
if /i "%~1"=="norestart" set "NORESTART=1"

net session >nul 2>&1
if not errorlevel 1 goto elevated
set "ARGS="
if defined NORESTART set "ARGS= -ArgumentList 'norestart'"
powershell -NoProfile -Command "Start-Process -FilePath '%~f0'%ARGS% -Verb RunAs"
exit /b

:elevated

set "DGKEY=HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard"
set "STATEDIR=%ProgramData%\CMLLabKit"
set "STATE=%STATEDIR%\hyperv-before.txt"

echo Switching to CML mode: turning Hyper-V and VBS off.
echo.

if exist "%STATE%" goto change
set "HLT="
for /f "tokens=2" %%a in ('bcdedit /enum {current} ^| findstr /i /c:"hypervisorlaunchtype"') do set "HLT=%%a"
if /i "%HLT%"=="Off" (
    echo Hyper-V is already off, so there was nothing to save.
    goto change
)
set "VBS="
for /f "tokens=3" %%a in ('reg query "%DGKEY%" /v EnableVirtualizationBasedSecurity 2^>nul ^| findstr /i /c:"EnableVirtualizationBasedSecurity"') do set "VBS=%%a"
if not exist "%STATEDIR%" mkdir "%STATEDIR%"
rem Only administrators and Windows itself may change this folder; other
rem accounts can read it. (By default, any user can add files in ProgramData.)
icacls "%STATEDIR%" /inheritance:r /grant:r *S-1-5-32-544:(OI)(CI)F *S-1-5-18:(OI)(CI)F *S-1-5-32-545:(OI)(CI)RX >nul
> "%STATE%" echo HLT=%HLT%
>> "%STATE%" echo VBS=%VBS%
echo Saved the current settings, so "Switch to Hyper-V mode.cmd" can put them back.
echo.

:change
bcdedit /set {current} hypervisorlaunchtype off
if errorlevel 1 goto failed

reg add "%DGKEY%" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f
if errorlevel 1 goto failed

echo.
echo Done. Anything that needs Hyper-V, like WSL 2, Docker or Windows Sandbox,
echo will not work until you run "Switch to Hyper-V mode.cmd".
if defined NORESTART (
    echo Nothing restarts now. The CML VM can be built, but it won't start until you restart Windows.
    echo Press any key to close this window.
    pause >nul
    exit /b 0
)
rem "choice" rather than "pause": pause takes any key, even the Alt of Alt+F4,
rem so there was no way to close the window without restarting.
echo Restart now? Save your work first. Type Y to restart, or N to restart later.
echo You can also close this window to restart later.
choice /c YN /n
if errorlevel 2 (
    echo Not restarting. CML mode starts after your next restart.
    echo Press any key to close this window.
    pause >nul
    exit /b 0
)
shutdown /r /t 5 /c "Restarting into CML mode"
exit /b

:failed
echo.
echo Something went wrong, so nothing will restart. Press any key to close.
pause >nul
exit /b 1
