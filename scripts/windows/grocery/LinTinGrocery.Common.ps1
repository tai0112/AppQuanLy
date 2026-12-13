# Dung chung cho cac script dich vu LinTinGrocery (worker Di cho). Khong chua bi mat.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ServiceName = 'LinTinGrocery'
$script:DisplayName = 'LinTin - Thu thap gia Di cho'
$script:Description = 'Worker thu thap gia Di cho theo ngan sach (LinTin). Mot tien trinh, lich 05:30 gio VN, doc cau hinh nguon tu SQL.'
$script:DefaultInstallDir = 'D:\LinTinGrocery'

function Assert-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Hay chay PowerShell bang quyen Administrator.'
    }
}

function Get-LinTinService { Get-Service -Name $script:ServiceName -ErrorAction SilentlyContinue }

function Stop-LinTinService([int]$TimeoutSeconds = 60) {
    $svc = Get-LinTinService
    if ($null -eq $svc -or $svc.Status -eq 'Stopped') { return }
    Write-Host "Dung dich vu $($script:ServiceName) (cho toi da $TimeoutSeconds s de luot dang chay dung an toan)..."
    Stop-Service -Name $script:ServiceName -ErrorAction Stop
    $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds($TimeoutSeconds))
}

# Chep ban moi vao thu muc cai dat, GIU NGUYEN: appsettings.Production.json, logs\
function Copy-LinTinPayload([string]$From, [string]$To) {
    if (-not (Test-Path (Join-Path $From 'LHT.Grocery.Worker.exe'))) { throw "Khong thay LHT.Grocery.Worker.exe trong $From" }
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    $keep = @('appsettings.Production.json', 'logs')
    Get-ChildItem -Path $From | Where-Object { $keep -notcontains $_.Name } | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $To -Recurse -Force
    }
}

# Thu muc cai dat chi cho Administrators + SYSTEM + tai khoan ao cua dich vu (doc/ghi log)
function Set-LinTinAcl([string]$Dir) {
    $acct = "NT SERVICE\$($script:ServiceName)"
    & icacls $Dir /inheritance:r /grant:r 'Administrators:(OI)(CI)F' 'SYSTEM:(OI)(CI)F' "${acct}:(OI)(CI)RX" | Out-Null
    $logs = Join-Path $Dir 'logs'
    New-Item -ItemType Directory -Force -Path $logs | Out-Null
    & icacls $logs /grant:r "${acct}:(OI)(CI)M" | Out-Null
    $prod = Join-Path $Dir 'appsettings.Production.json'
    if (Test-Path $prod) { & icacls $prod /inheritance:r /grant:r 'Administrators:F' 'SYSTEM:F' "${acct}:R" | Out-Null }
}
