@echo off
rem qc for Windows: lets cmd, Task Scheduler and other programs run qc.ps1.
setlocal
set "QC_PS=pwsh.exe"
where pwsh.exe >nul 2>&1 || set "QC_PS=powershell.exe"
"%QC_PS%" -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%~dp0qc.ps1" %*
exit /b %ERRORLEVEL%
