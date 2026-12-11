@echo off
setlocal EnableExtensions
REM ======================================================================
REM  Build + cap nhat LinTin tren server - bam dup de chay.
REM  Thay cho: git pull -> mo Visual Studio -> Publish / build web bang tay.
REM    1 = Chi FE (Flutter web -> wwwroot)
REM    2 = Chi BE (API .NET)
REM    3 = Ca FE + BE (pull code mot lan, build ca hai)
REM  Chay khong hoi: BuildLinTin.bat fe ^| be ^| all
REM  Khong dung toi: appsettings.Production.json, logs, thu muc uploads/releases.
REM ======================================================================

REM ---------- CAU HINH DUONG DAN (sua cho dung may server) ----------
REM Thu muc ma nguon (chua app\ va server\). Mac dinh: thu muc chua file .bat nay.
set "REPO=%~dp0"
REM Thu muc IIS dang chay API (giong PublishUrl trong FolderProfile.pubxml). FE chep vao DEPLOY\wwwroot.
set "DEPLOY=D:\BuildApiApp"
REM Ten Application Pool trong IIS (de trong neu khong muon dung/chay lai pool).
set "APPPOOL="
REM Nhanh git can lay ve.
set "BRANCH=main"
REM Lenh flutter (de "flutter" neu da co trong PATH, hoac duong dan day du toi flutter.bat).
set "FLUTTER=flutter"
REM ------------------------------------------------------------------

if "%REPO:~-1%"=="\" set "REPO=%REPO:~0,-1%"
set "PROJ=%REPO%\server\src\LHT.Api\LHT.Api.csproj"
set "STAGE=%TEMP%\LinTin_BE_publish"

set "MODE=%~1"
if /i "%MODE%"=="fe" goto :run
if /i "%MODE%"=="be" goto :run
if /i "%MODE%"=="all" goto :run
echo.
echo === Build LinTin ===
echo   1. Chi FE  (web)
echo   2. Chi BE  (API)
echo   3. Ca FE + BE
echo.
choice /c 123 /n /m "Chon 1, 2 hoac 3: "
if errorlevel 3 (set "MODE=all") else if errorlevel 2 (set "MODE=be") else set "MODE=fe"

:run
set "DO_FE=0" & set "DO_BE=0"
if /i "%MODE%"=="fe" set "DO_FE=1"
if /i "%MODE%"=="be" set "DO_BE=1"
if /i "%MODE%"=="all" (set "DO_FE=1" & set "DO_BE=1")

echo.
echo   Che do   : %MODE%
echo   Ma nguon : %REPO%
echo   Chep toi : %DEPLOY%
echo.

REM ---------- Kiem tra cong cu ----------
if not exist "%REPO%\server" if not exist "%REPO%\app" (echo [LOI] %REPO% khong phai thu muc ma nguon LinTin - sua bien REPO. & goto :fail)
if "%DO_BE%"=="1" (
  where dotnet >nul 2>&1 || (echo [LOI] Chua cai .NET SDK ^(dotnet^). & goto :fail)
)
if "%DO_FE%"=="1" (
  call "%FLUTTER%" --version >nul 2>&1 || (echo [LOI] Khong chay duoc Flutter ^("%FLUTTER%"^) - cai Flutter hoac sua bien FLUTTER. & goto :fail)
)

REM ---------- 1) Lay code moi (mot lan cho ca FE va BE) ----------
where git >nul 2>&1
if errorlevel 1 (
  echo [git] Khong co git - bo qua buoc lay code.
) else (
  echo [git] pull %BRANCH% ...
  git -C "%REPO%" pull --ff-only origin %BRANCH%
  if errorlevel 1 (echo [LOI] git pull that bai - co the dang co sua doi tai cho tren server. & goto :fail)
)

REM ---------- 2) Build tat ca TRUOC khi dung site (build loi thi site cu van chay) ----------
if "%DO_FE%"=="1" (
  echo [FE] flutter pub get + build web ...
  pushd "%REPO%\app"
  call "%FLUTTER%" pub get
  if errorlevel 1 (popd & echo [LOI] flutter pub get that bai. & goto :fail)
  call "%FLUTTER%" build web --release
  if errorlevel 1 (popd & echo [LOI] Build FE that bai - site cu van chay. & goto :fail)
  popd
)
if "%DO_BE%"=="1" (
  echo [BE] dotnet publish Release ...
  if exist "%STAGE%" rmdir /s /q "%STAGE%"
  dotnet publish "%PROJ%" -c Release -o "%STAGE%" --nologo
  if errorlevel 1 (echo [LOI] Build BE that bai - site cu van chay. & goto :fail)
)

REM ---------- 3) Chep BE (tam dung site de IIS nha file .dll) ----------
if not exist "%DEPLOY%" mkdir "%DEPLOY%"
if "%DO_BE%"=="1" (
  echo [BE] Tam dung site + chep file ...
  > "%DEPLOY%\app_offline.htm" echo ^<html^>^<body style="font-family:sans-serif;text-align:center;padding-top:20vh"^>Dang cap nhat LinTin, vui long thu lai sau it giay...^</body^>^</html^>
  if not "%APPPOOL%"=="" "%windir%\system32\inetsrv\appcmd.exe" stop apppool /apppool.name:"%APPPOOL%" >nul 2>&1
  timeout /t 3 /nobreak >nul
  robocopy "%STAGE%" "%DEPLOY%" /E /R:5 /W:2 /NFL /NDL /NP /NJH /XD wwwroot logs /XF app_offline.htm appsettings.Production.json
  if errorlevel 8 (
    echo [LOI] Chep file BE that bai.
    call :startsite
    goto :fail
  )
)

REM ---------- 4) Chep FE vao wwwroot (khong can dung site) ----------
if "%DO_FE%"=="1" (
  echo [FE] Chep web vao %DEPLOY%\wwwroot ...
  robocopy "%REPO%\app\build\web" "%DEPLOY%\wwwroot" /E /R:5 /W:2 /NFL /NDL /NP /NJH
  if errorlevel 8 (
    echo [LOI] Chep file FE that bai.
    if "%DO_BE%"=="1" call :startsite
    goto :fail
  )
)

if "%DO_BE%"=="1" (
  call :startsite
  rmdir /s /q "%STAGE%" >nul 2>&1
)

echo.
echo === XONG (%MODE%). BE tu migrate DB khi khoi dong; FE: tai lai trang (Ctrl+F5) de thay ban moi. ===
if "%~1"=="" pause
exit /b 0

:startsite
if not "%APPPOOL%"=="" "%windir%\system32\inetsrv\appcmd.exe" start apppool /apppool.name:"%APPPOOL%" >nul 2>&1
del "%DEPLOY%\app_offline.htm" >nul 2>&1
exit /b 0

:fail
echo.
echo === THAT BAI - xem thong bao phia tren. ===
if "%~1"=="" pause
exit /b 1
