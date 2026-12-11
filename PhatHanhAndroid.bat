@echo off
REM Cong cu phat hanh ban cap nhat Android LinTin - bam dup de mo.
REM Giao dien: scripts\publish-android-gui.ps1 (chay scripts\publish-android.ps1 ben duoi).
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0scripts\publish-android-gui.ps1"
if errorlevel 1 (
  echo.
  echo Cong cu phat hanh gap loi - xem thong bao phia tren.
  pause
)
