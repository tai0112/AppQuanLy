<#
.SYNOPSIS
  Trang thai dich vu LinTinGrocery + log gan nhat + (tuy chon) trang thai SQL qua chinh worker (--status, chi doc).
#>
param(
    [string]$InstallDir = 'D:\LinTinGrocery',
    [switch]$Sql
)
. (Join-Path $PSScriptRoot 'LinTinGrocery.Common.ps1')
$svc = Get-LinTinService
if ($null -eq $svc) { Write-Host "Chua cai dich vu $ServiceName."; return }
$cim = Get-CimInstance Win32_Service -Filter "Name='$ServiceName'"
Write-Host ("Dich vu : {0} ({1}), tai khoan {2}, khoi dong {3}" -f $svc.Status, $cim.ProcessId, $cim.StartName, $cim.StartMode)
if (Test-Path (Join-Path $InstallDir 'VERSION.txt')) { Get-Content (Join-Path $InstallDir 'VERSION.txt') }
$log = Get-ChildItem (Join-Path $InstallDir 'logs') -Filter 'grocery-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($log) { Write-Host "--- $($log.Name) (20 dong cuoi)"; Get-Content $log.FullName -Tail 20 }
if ($Sql) {
    $env:DOTNET_ENVIRONMENT = 'Production'
    & (Join-Path $InstallDir 'LHT.Grocery.Worker.exe') --status
}
