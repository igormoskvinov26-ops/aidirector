"""Собрать «Диагностика-Пульта.bat» — один файл для салона.

    python3 installer/build_diag.py

Внутри батника лежит весь run-diagnostics.ps1 (он и остаётся исходником).
Батник находит в себе метку, выписывает всё после неё во временный .ps1 с
BOM и запускает его. cmd.exe до этой части не доходит: перед ней exit /b.
Комментарии батника — только ASCII, файл — CRLF без BOM: так он уже работал
на компьютере салона (кириллица в rem сразу после chcp 65001 ломалась).
"""

from pathlib import Path

HERE = Path(__file__).resolve().parent
МЕТКА = "#PULT-DIAG-SCRIPT"

ГОЛОВА = r"""@echo off
chcp 65001 >nul
rem Pult diagnostics, single file: double-click it. Writes a Markdown report to
rem the Desktop. Read-only, no passwords or keys in the report.
rem The PowerShell script is embedded below the exit line.
set "PULT_DIAG_SELF=%~f0"
set "PULT_DIAG_HERE=%~dp0"
set "PULT_DIAG_PS=%TEMP%\pult-diagnostics-%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:PULT_DIAG_SELF, [Text.Encoding]::UTF8); $m = '#PULT-DIAG' + '-SCRIPT'; $i = $s.IndexOf($m); [IO.File]::WriteAllText($env:PULT_DIAG_PS, $s.Substring($i + $m.Length), (New-Object Text.UTF8Encoding($true)))"
powershell -NoProfile -ExecutionPolicy Bypass -File "%PULT_DIAG_PS%"
del /f /q "%PULT_DIAG_PS%" >nul 2>&1
pause
exit /b
"""


def main() -> Path:
    скрипт = (HERE / "run-diagnostics.ps1").read_bytes().decode("utf-8-sig").replace("\r\n", "\n")
    assert МЕТКА not in скрипт and МЕТКА not in ГОЛОВА
    for строка in ГОЛОВА.splitlines():
        assert строка.isascii(), строка
    текст = ГОЛОВА + МЕТКА + "\n" + скрипт
    выход = HERE / "Диагностика-Пульта.bat"
    выход.write_bytes(текст.replace("\r\n", "\n").replace("\n", "\r\n").encode("utf-8"))
    return выход


if __name__ == "__main__":
    print(main())
