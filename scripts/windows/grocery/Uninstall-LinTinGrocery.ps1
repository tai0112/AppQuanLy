<#
.SYNOPSIS
  Go dich vu LinTinGrocery. Mac dinh GIU thu muc cai dat (cau hinh + log); -RemoveFiles de xoa ca thu muc.
  Khong dong toi SQL: gia va lich su gia van con nguyen.
#>
param(
    [string]$InstallDir = 'D:\LinTinGrocery',
    [switch]$RemoveFiles
)
. (Join-Path $PSScriptRoot 'LinTinGrocery.Common.ps1')
Assert-Admin
if (Get-LinTinService) {
    Stop-LinTinService
    & sc.exe delete $ServiceName | Out-Null
    Write-Host "Da go dich vu $ServiceName."
} else {
    Write-Host "Khong co dich vu $ServiceName."
}
if ($RemoveFiles -and (Test-Path $InstallDir)) {
    Remove-Item $InstallDir -Recurse -Force
    Write-Host "Da xoa $InstallDir."
}
