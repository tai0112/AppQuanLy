<#
.SYNOPSIS
  Cap nhat dich vu LinTinGrocery tu goi moi (thu muc da giai nen hoac thu muc publish).
.DESCRIPTION
  Kiem tra SHA-256 neu co -Zip + file .sha256. Dung dich vu an toan (luot dang chay dung giua chung, lease het han,
  lan sau chay tiep tu checkpoint) -> sao luu ban cu vao <InstallDir>.bak -> chep ban moi (giu appsettings.Production.json, logs)
  -> khoi dong lai. Khoi dong loi -> tu phuc hoi ban cu.
.EXAMPLE
  .\Update-LinTinGrocery.ps1 -Zip D:\Downloads\LinTinGrocery-win-x64-abc1234.zip
  .\Update-LinTinGrocery.ps1 -PackageDir D:\Temp\LinTinGrocery-new
#>
param(
    [string]$InstallDir = 'D:\LinTinGrocery',
    [string]$PackageDir,
    [string]$Zip,
    # Chua co appsettings.Production.json -> lay chuoi ket noi tu file nay cua API ('' = khong lay)
    [string]$ApiConfig = 'D:\BuildApiApp\appsettings.Production.json'
)
. (Join-Path $PSScriptRoot 'LinTinGrocery.Common.ps1')
Assert-Admin
if (-not (Get-LinTinService)) { throw "Chua co dich vu $ServiceName - dung Install-LinTinGrocery.ps1." }

$tmp = $null
if ($Zip) {
    $shaFile = "$Zip.sha256"
    if (Test-Path $shaFile) {
        $expected = ((Get-Content $shaFile -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
        $actual = (Get-FileHash -Algorithm SHA256 -Path $Zip).Hash.ToLowerInvariant()
        if ($expected -ne $actual) { throw "SHA-256 khong khop: $actual (mong doi $expected)" }
        Write-Host 'SHA-256 khop.'
    } else {
        Write-Warning "Khong co $shaFile - bo qua kiem tra SHA-256."
    }
    $tmp = Join-Path $env:TEMP ("LinTinGrocery_" + [Guid]::NewGuid().ToString('N'))
    Expand-Archive -Path $Zip -DestinationPath $tmp -Force
    $PackageDir = $tmp
}
if (-not $PackageDir) { throw 'Can -Zip hoac -PackageDir.' }
$from = if (Test-Path (Join-Path $PackageDir 'app')) { Join-Path $PackageDir 'app' } else { $PackageDir }

$bak = "$InstallDir.bak"
Stop-LinTinService
Initialize-LinTinConfig -Dir $InstallDir -ApiConfig $ApiConfig
if (Test-Path $bak) { Remove-Item $bak -Recurse -Force }
Copy-Item -Path $InstallDir -Destination $bak -Recurse -Force
try {
    Copy-LinTinPayload -From $from -To $InstallDir
    if (Test-Path (Join-Path $PackageDir 'scripts')) { Copy-Item (Join-Path $PackageDir 'scripts') $InstallDir -Recurse -Force }
    if (Test-Path (Join-Path $PackageDir 'VERSION.txt')) { Copy-Item (Join-Path $PackageDir 'VERSION.txt') $InstallDir -Force }
    Set-LinTinAcl -Dir $InstallDir
    Start-Service -Name $ServiceName
    (Get-LinTinService).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
    Write-Host "Da cap nhat $ServiceName. Ban cu: $bak"
} catch {
    Write-Warning "Cap nhat loi: $($_.Exception.Message) - phuc hoi ban cu."
    Stop-LinTinService
    # Xoa noi dung (khong xoa chinh thu muc: cua so CMD / Explorer dang mo trong do se khoa thu muc) roi chep lai ban cu
    Get-ChildItem -Path $InstallDir -Force | Where-Object { $_.Name -ne 'logs' } | Remove-Item -Recurse -Force
    Get-ChildItem -Path $bak -Force | Where-Object { $_.Name -ne 'logs' } | Copy-Item -Destination $InstallDir -Recurse -Force
    try { Start-Service -Name $ServiceName } catch { Write-Warning "Ban cu cung khong khoi dong duoc: $($_.Exception.Message)" }
    throw
} finally {
    if ($tmp -and (Test-Path $tmp)) { Remove-Item $tmp -Recurse -Force }
}
