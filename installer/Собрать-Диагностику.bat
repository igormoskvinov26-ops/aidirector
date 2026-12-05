@echo off
chcp 65001 >nul
rem Pult diagnostics: checks the whole connection chain (Docker, containers,
rem addresses in the salon network, YCLIENTS, the shared server) and saves
rem everything into one Markdown file on the Desktop. Read-only, no secrets.
rem Comments are plain ASCII on purpose: Cyrillic right after chcp 65001 has
rem been seen to get garbled by cmd.exe.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-diagnostics.ps1"
pause
