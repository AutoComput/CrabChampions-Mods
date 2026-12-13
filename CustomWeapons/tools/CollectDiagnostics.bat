@echo off
rem Collects logs for a CustomWeapons bug report into a zip on your Desktop.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0CollectDiagnostics.ps1"
pause
