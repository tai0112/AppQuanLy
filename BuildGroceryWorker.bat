@echo off
setlocal EnableExtensions
REM ======================================================================
REM  Build + cap nhat worker Di cho (dich vu Windows LinTinGrocery) tren server.
REM  Khong dong toi API / IIS / BuildBE.bat / BuildFE.bat.
REM  Lan dau: chay voi tham so "install"  -> BuildGroceryWorker.bat install
REM  Cac lan sau: bam dup (cap nhat).
REM  Giu nguyen appsettings.Production.json, logs cua worker. Chua co appsettings.Production.json
REM  -> tu tao tu chuoi ket noi cua API (D:\BuildApiApp\appsettings.Production.json, dung chung tai khoan SQL).
REM ======================================================================

REM ---------- CAU HINH ----------
set "REPO=%~dp0"
set "INSTALL=D:\LinTinGrocery"
set "BRANCH=main"
REM ------------------------------

if "%REPO:~-1%"=="\" set "REPO=%REPO:~0,-1%"
set "PROJ=%REPO%\server\src\LHT.Grocery.Worker\LHT.Grocery.Worker.csproj"
set "STAGE=%TEMP%\LinTinGrocery_publish"
set "MODE=%~1"
if "%MODE%"=="" set "MODE=update"

net session >nul 2>&1 || (echo [LOI] Hay chay bang quyen Administrator. & goto :fail)
where dotnet >nul 2>&1 || (echo [LOI] Chua cai .NET SDK ^(dotnet^). & goto :fail)

where git >nul 2>&1
if errorlevel 1 (
  echo [git] Khong co git - bo qua buoc lay code.
) else (
  echo [git] pull %BRANCH% ...
  git -C "%REPO%" pull --ff-only origin %BRANCH% || (echo [LOI] git pull that bai. & goto :fail)
)

echo [build] dotnet publish win-x64 self-contained ...
if exist "%STAGE%" rmdir /s /q "%STAGE%"
dotnet publish "%PROJ%" -c Release -r win-x64 --self-contained true -p:DebugType=None -p:DebugSymbols=false -o "%STAGE%\app" -nologo
if errorlevel 1 (echo [LOI] Build that bai - dich vu dang chay khong bi dung. & goto :fail)
del /q "%STAGE%\app\appsettings.Development.json" >nul 2>&1
xcopy /e /i /q /y "%REPO%\scripts\windows\grocery" "%STAGE%\scripts" >nul

if /i "%MODE%"=="install" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%STAGE%\scripts\Install-LinTinGrocery.ps1" -InstallDir "%INSTALL%" -PackageDir "%STAGE%"
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%STAGE%\scripts\Update-LinTinGrocery.ps1" -InstallDir "%INSTALL%" -PackageDir "%STAGE%"
)
if errorlevel 1 goto :fail
echo.
echo [OK] Xong (%MODE%).
pause
exit /b 0

:fail
echo.
echo [THAT BAI]
pause
exit /b 1
