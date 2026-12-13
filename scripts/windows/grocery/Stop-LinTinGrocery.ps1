<#
.SYNOPSIS
  Dung an toan dich vu LinTinGrocery (luot dang chay dung giua chung; lan sau tiep tuc tu checkpoint). -Disable: khong tu chay lai khi khoi dong may.
#>
param([switch]$Disable)
. (Join-Path $PSScriptRoot 'LinTinGrocery.Common.ps1')
Assert-Admin
Stop-LinTinService
if ($Disable) { Set-Service -Name $ServiceName -StartupType Disabled; Write-Host 'Da dung va tat tu khoi dong.' } else { Write-Host 'Da dung.' }
