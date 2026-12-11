@echo off
setlocal EnableExtensions
REM ======================================================================
REM  Build + publish API .NET (BE) LinTin tren server - bam dup de chay.
REM  Thay cho: git pull -> mo Visual Studio -> Publish (FolderProfile).
REM  Cac buoc: git pull -> dotnet publish Release -> dung site (app_offline)
REM            -> chep sang thu muc chay -> chay lai site.
REM  Khong dung toi: wwwroot (FE do file build FE lo), appsettings.Production.json,
REM  logs tren server.
REM ======================================================================

REM ---------- CAU HINH DUONG DAN (sua cho dung may server) ----------
REM Thu muc ma nguon (chua thu muc server\). Mac dinh: thu muc chua file .bat nay.
set "REPO=%~dp0"
REM Thu muc IIS dang chay API (giong PublishUrl trong FolderProfile.pubxml).
set "DEPLOY=D:\BuildApiApp"
REM Ten Application Pool trong IIS (de trong neu khong muon recycle).
set "APPPOOL="
REM Nhanh git can lay ve.
set "BRANCH=main"
REM ------------------------------------------------------------------

if "%REPO:~-1%"=="\" set "REPO=%REPO:~0,-1%"
set "PROJ=%REPO%\server\src\LHT.Api\LHT.Api.csproj"
set "STAGE=%TEMP%\LinTin_BE_publish"

echo.
echo === Build BE LinTin ===
echo   Ma nguon : %REPO%
echo   Chep toi : %DEPLOY%
echo.

if not exist "%PROJ%" (
  echo [LOI] Khong thay %PROJ% - kiem tra bien REPO.
  goto :fail
)
where dotnet >nul 2>&1 || (echo [LOI] Chua cai .NET SDK ^(dotnet^) tren may nay. & goto :fail)

REM 1) Lay code moi
where git >nul 2>&1 && (
  echo [1/5] git pull %BRANCH% ...
  git -C "%REPO%" pull --ff-only origin %BRANCH% || (echo [LOI] git pull that bai - co the dang co sua doi tai cho tren server. & goto :fail)
) || echo [1/5] Khong co git - bo qua buoc lay code.

REM 2) Publish ra thu muc tam (site van chay binh thuong trong luc build)
echo [2/5] dotnet publish Release ...
if exist "%STAGE%" rmdir /s /q "%STAGE%"
dotnet publish "%PROJ%" -c Release -o "%STAGE%" --nologo || (echo [LOI] Build that bai - site cu van chay, chua bi dong. & goto :fail)

REM 3) Dung site trong luc chep (IIS nha khoa file .dll)
echo [3/5] Tam dung site ...
if not exist "%DEPLOY%" mkdir "%DEPLOY%"
> "%DEPLOY%\app_offline.htm" echo ^<html^>^<body style="font-family:sans-serif;text-align:center;padding-top:20vh"^>Dang cap nhat LinTin, vui long thu lai sau it giay...^</body^>^</html^>
if not "%APPPOOL%"=="" "%windir%\system32\inetsrv\appcmd.exe" stop apppool /apppool.name:"%APPPOOL%" >nul 2>&1
timeout /t 3 /nobreak >nul

REM 4) Chep ban moi (giu wwwroot FE, cau hinh rieng va log cua server)
echo [4/5] Chep file ...
robocopy "%STAGE%" "%DEPLOY%" /E /R:5 /W:2 /NFL /NDL /NP /NJH ^
  /XD wwwroot logs ^
  /XF app_offline.htm appsettings.Production.json
if errorlevel 8 (
  echo [LOI] Chep file that bai.
  del "%DEPLOY%\app_offline.htm" >nul 2>&1
  if not "%APPPOOL%"=="" "%windir%\system32\inetsrv\appcmd.exe" start apppool /apppool.name:"%APPPOOL%" >nul 2>&1
  goto :fail
)

REM 5) Chay lai site
echo [5/5] Chay lai site ...
if not "%APPPOOL%"=="" "%windir%\system32\inetsrv\appcmd.exe" start apppool /apppool.name:"%APPPOOL%" >nul 2>&1
del "%DEPLOY%\app_offline.htm" >nul 2>&1
rmdir /s /q "%STAGE%" >nul 2>&1

echo.
echo === XONG: BE da cap nhat. API tu migrate DB khi khoi dong lan dau. ===
pause
exit /b 0

:fail
echo.
echo === THAT BAI - xem thong bao phia tren. ===
pause
exit /b 1
