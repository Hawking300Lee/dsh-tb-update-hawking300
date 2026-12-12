@echo off
rem Hidden launcher for dsh-icon-keeper.ps1; both live in <DSH>\programfile\icon-work
start "" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0dsh-icon-keeper.ps1" %*