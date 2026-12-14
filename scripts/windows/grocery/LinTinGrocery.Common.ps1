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

# Chua co appsettings.Production.json cua worker -> tao tu chuoi ket noi cua API (dung chung tai khoan SQL voi API).
# Chi chep ConnectionStrings:Default, khong in mat khau. Da co file thi KHONG dong vao (quan tri co the doi sang login rieng).
function Initialize-LinTinConfig([string]$Dir, [string]$ApiConfig) {
    $prod = Join-Path $Dir 'appsettings.Production.json'
    if (Test-Path $prod) { return }
    if (-not $ApiConfig) { return }
    # appsettings.Production.json cua API truoc, roi appsettings.json cung thu muc
    $candidates = @($ApiConfig, (Join-Path (Split-Path -Parent $ApiConfig) 'appsettings.json')) | Select-Object -Unique
    $cs = $null
    foreach ($file in $candidates) {
        if (-not (Test-Path $file)) { continue }
        try { $api = Get-Content -Path $file -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { Write-Warning "Khong doc duoc $file (JSON loi) - bo qua."; continue }
        if ($api.PSObject.Properties['ConnectionStrings'] -and $api.ConnectionStrings.PSObject.Properties['Default']) {
            $v = [string]$api.ConnectionStrings.Default
            if (-not [string]::IsNullOrWhiteSpace($v)) { $cs = $v; Write-Host "Lay chuoi ket noi tu $file"; break }
        }
    }
    if ([string]::IsNullOrWhiteSpace($cs)) {
        Write-Warning "Chua co $prod va khong tim thay ConnectionStrings:Default cua API ($($candidates -join ', ')) - tao file nay bang tay (mau trong docs/GROCERY.md)."
        return
    }
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $json = @{ ConnectionStrings = @{ Default = $cs } } | ConvertTo-Json -Depth 3
    [IO.File]::WriteAllText($prod, $json, (New-Object Text.UTF8Encoding($false)))
    Write-Host "Da tao $prod tu chuoi ket noi cua API (dung chung tai khoan SQL)."
}
