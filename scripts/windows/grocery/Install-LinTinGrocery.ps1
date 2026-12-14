<#
.SYNOPSIS
  Cai dich vu Windows LinTinGrocery tu goi da giai nen (LinTinGrocery-win-x64-*.zip).
.DESCRIPTION
  - Chep ung dung vao -InstallDir (mac dinh D:\LinTinGrocery), giu appsettings.Production.json neu da co.
  - Tao dich vu chay bang tai khoan ao "NT SERVICE\LinTinGrocery" (khong dung LocalSystem / sa), khoi dong tu dong (tre).
  - Dat DOTNET_ENVIRONMENT=Production cho rieng dich vu. KHONG ghi chuoi ket noi: quan tri tao appsettings.Production.json
    (mau trong docs/GROCERY.md) voi login SQL rieng chi co quyen doc/ghi du lieu.
  - Khong khoi dong neu chua co appsettings.Production.json (tranh chay voi cau hinh rong).
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\Install-LinTinGrocery.ps1 -InstallDir D:\LinTinGrocery
#>
param(
    [string]$InstallDir = 'D:\LinTinGrocery',
    [string]$PackageDir = (Split-Path -Parent $PSScriptRoot),
    [switch]$NoStart,
    # Chua co appsettings.Production.json -> lay chuoi ket noi tu file nay cua API ('' = khong lay)
    [string]$ApiConfig = 'D:\BuildApiApp\appsettings.Production.json'
)
. (Join-Path $PSScriptRoot 'LinTinGrocery.Common.ps1')
Assert-Admin

$from = Join-Path $PackageDir 'app'
if (Get-LinTinService) { throw "Dich vu $ServiceName da ton tai - dung Update-LinTinGrocery.ps1." }

Copy-LinTinPayload -From $from -To $InstallDir
Copy-Item -Path (Join-Path $PackageDir 'scripts') -Destination $InstallDir -Recurse -Force
if (Test-Path (Join-Path $PackageDir 'VERSION.txt')) { Copy-Item (Join-Path $PackageDir 'VERSION.txt') $InstallDir -Force }

$exe = Join-Path $InstallDir 'LHT.Grocery.Worker.exe'
New-Service -Name $ServiceName -BinaryPathName "`"$exe`" --loop" -DisplayName $DisplayName -Description $Description -StartupType Automatic | Out-Null
& sc.exe config $ServiceName obj= "NT SERVICE\$ServiceName" start= delayed-auto | Out-Null
# Tu khoi dong lai khi loi: 1 phut, 5 phut, 15 phut; dem lai sau 1 ngay
& sc.exe failure $ServiceName reset= 86400 actions= restart/60000/restart/300000/restart/900000 | Out-Null
$reg = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
New-ItemProperty -Path $reg -Name 'Environment' -PropertyType MultiString -Value @('DOTNET_ENVIRONMENT=Production') -Force | Out-Null

Initialize-LinTinConfig -Dir $InstallDir -ApiConfig $ApiConfig
Set-LinTinAcl -Dir $InstallDir

$prod = Join-Path $InstallDir 'appsettings.Production.json'
if (-not (Test-Path $prod)) {
    Write-Warning "Chua co $prod - tao file nay (ConnectionStrings:Default voi login SQL rieng) roi chay: Start-Service $ServiceName"
    return
}
if (-not $NoStart) {
    Start-Service -Name $ServiceName
    Write-Host "Da cai va khoi dong $ServiceName tai $InstallDir"
} else {
    Write-Host "Da cai $ServiceName (chua khoi dong)."
}
