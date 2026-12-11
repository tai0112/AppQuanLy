<#
.SYNOPSIS
  Build -> kiem tra -> dua APK len may chu -> thu tai ve -> cong bo ban cap nhat Android cua LinTin (ban Windows cua publish-android.sh).

.EXAMPLE
  .\scripts\publish-android.ps1 -DryRun
  Chi build + kiem tra chu ky / package / version (khong gui gi).

.EXAMPLE
  .\scripts\publish-android.ps1 -Notes "Sửa lỗi đồng bộ"
  Build + kiem tra + phat len may chu mac dinh (hoi tai khoan / mat khau quan tri).

.EXAMPLE
  .\scripts\publish-android.ps1 -Apk D:\LinTin-1.0.9-2015.apk -NotesFile notes.txt
  Dung APK co san, bo buoc build.

.EXAMPLE
  .\scripts\publish-android.ps1 -NoSplit -NotesFile notes.txt
  Chi phat APK universal (bo APK theo ABI).

.NOTES
  Mac dinh build APK universal + APK rieng arm64-v8a / armeabi-v7a (nhe hon ~40%), cung versionCode; app tu chon APK theo ABI.
  Chay duoc tren Windows PowerShell 5.1 va PowerShell 7. Neu bi chan: PowerShell -ExecutionPolicy Bypass -File .\scripts\publish-android.ps1 ...
  Bien moi truong (tuy chon):
    LINTIN_EXPECTED_CERT_SHA256   fingerprint chung chi ky da duyet (mac dinh: khoa da ky moi APK da phat)
    LINTIN_ADMIN_LOGIN / LINTIN_ADMIN_PASSWORD   tai khoan co quyen QUAN_TRI.PHAT_HANH_APP (thieu mat khau -> hoi, khong hien)
    LINTIN_ACCESS_TOKEN           thay cho dang nhap
    ANDROID_HOME / ANDROID_SDK_ROOT, JAVA_HOME, FLUTTER
  Ky release: app\android\key.properties (storeFile dung dau /) hoac LINTIN_KEYSTORE_PATH/... (Gradle tu dung neu thieu).
  Loi o bat ky buoc nao -> dung, ban dang phat (latest) giu nguyen.
#>
[CmdletBinding()]
param(
    [string]$Server = 'https://api.lehuutai.xyz',
    [string]$Notes = '',
    [string]$NotesFile = '',
    [string]$Apk = '',
    [switch]$NoSplit,
    [switch]$DryRun
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # thanh tien do cua Invoke-WebRequest lam tai/gui file lon cham di nhieu lan
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { } # chay an (tu cong cu phat hanh) co the khong co console
# Windows PowerShell 5.1 mac dinh chua bat TLS 1.2
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Root = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $Root 'app'
$Package = 'vn.lht.lht_money'
$ApprovedCertDefault = '3f5cfd7691e2301bf853b86ee715654266612e145c88ffcec4683ae1ef34fbde'
$MaxBytes = 100MB
$VersionCodeOffset = 2000 # khop app/android/app/build.gradle.kts (versionCode = 2000 + so build)

function Fail([string]$msg) { Write-Host "[LOI] $msg" -ForegroundColor Red; exit 1 }
function Step([string]$msg) { Write-Host ">> $msg" -ForegroundColor Cyan }

$expected = if ($env:LINTIN_EXPECTED_CERT_SHA256) { $env:LINTIN_EXPECTED_CERT_SHA256 } else { $ApprovedCertDefault }
$expected = ($expected -replace '[:\s]', '').ToLowerInvariant()
$Server = $Server.TrimEnd('/')
if ($NotesFile) { $Notes = (Get-Content -Raw -Encoding UTF8 $NotesFile).Trim() }
elseif ($Notes -and ($Notes.Contains([string][char]0xFFFD) -or $Notes -match '\w\?\w')) {
    # cmd.exe chuyen tham so qua bang ma ANSI -> dau tieng Viet thanh '?' truoc khi toi PowerShell
    Fail "Ghi chu bi mat dau tieng Viet ($Notes). Ghi noi dung vao file UTF-8 (VD notes.txt bang Notepad) roi dung -NotesFile notes.txt"
}

# ── Cong cu Android ─────────────────────────────────────────────────────────────────────────────────────────────
# Thu tu tim SDK: ANDROID_HOME / ANDROID_SDK_ROOT -> sdk.dir trong app\android\local.properties (Flutter tu ghi khi build)
# -> %LOCALAPPDATA%\Android\Sdk (Android Studio mac dinh)
$localSdk = $null
$localProps = Join-Path $AppDir 'android\local.properties'
if (Test-Path $localProps) {
    $line = Get-Content $localProps | Where-Object { $_ -match '^\s*sdk\.dir\s*=' } | Select-Object -First 1
    if ($line) { $localSdk = (($line -replace '^\s*sdk\.dir\s*=\s*', '') -replace '\\:', ':' -replace '\\\\', '\').Trim() }
}
$sdkCandidates = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, $localSdk, $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }))
$sdk = $sdkCandidates | Where-Object { $_ -and (Test-Path (Join-Path $_ 'build-tools')) } | Select-Object -First 1
if (-not $sdk) {
    Fail ("Khong thay Android SDK (can thu muc co build-tools). Da tim: " + (($sdkCandidates | Where-Object { $_ }) -join '; ') +
        ". Chay 'flutter doctor -v' xem dong 'Android SDK at ...', roi dat: setx ANDROID_HOME ""<duong dan do>"" va mo cua so moi.")
}
$bt = Get-ChildItem (Join-Path $sdk 'build-tools') -Directory |
    Where-Object { (Test-Path (Join-Path $_.FullName 'apksigner.bat')) -and (Test-Path (Join-Path $_.FullName 'aapt2.exe')) } |
    Sort-Object { try { [version]($_.Name -replace '-.*$', '') } catch { [version]'0.0' } } | Select-Object -Last 1
if (-not $bt) { Fail "Khong thay build-tools (apksigner.bat, aapt2.exe) trong $sdk" }
$apksigner = Join-Path $bt.FullName 'apksigner.bat'
$aapt2 = Join-Path $bt.FullName 'aapt2.exe'
$flutter = if ($env:FLUTTER) { $env:FLUTTER } else { 'flutter' }

# Java cho apksigner: Flutter tu dung JDK cua Android Studio nen build chay duoc ma khong can JAVA_HOME,
# con apksigner.bat thi bat buoc co java -> tim: JAVA_HOME -> 'flutter config' jdk-dir -> jbr cua Android Studio -> java tren PATH
function Test-Jdk($dir) { $dir -and (Test-Path (Join-Path $dir 'bin\java.exe')) }
$javaHome = $null
if (Test-Jdk $env:JAVA_HOME) { $javaHome = $env:JAVA_HOME }
if (-not $javaHome) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $cfg = (& $flutter config --list 2>$null) | Where-Object { "$_" -match '^\s*jdk-dir:\s*(.+)$' } | Select-Object -First 1
        if ($cfg -and ("$cfg" -match '^\s*jdk-dir:\s*(.+)$') -and (Test-Jdk $Matches[1].Trim())) { $javaHome = $Matches[1].Trim() }
    } catch { } finally { $ErrorActionPreference = $old }
}
if (-not $javaHome) {
    $studioDirs = @(
        $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Android\Android Studio' }),
        $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs\Android Studio' }),
        $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Android\Android Studio' })
    ) | Where-Object { $_ }
    foreach ($d in $studioDirs) {
        foreach ($sub in 'jbr', 'jre') {
            if (-not $javaHome -and (Test-Jdk (Join-Path $d $sub))) { $javaHome = Join-Path $d $sub }
        }
    }
}
if (-not $javaHome) {
    $javaCmd = Get-Command java.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($javaCmd) { $javaHome = Split-Path (Split-Path $javaCmd.Source -Parent) -Parent }
}
if (-not $javaHome) {
    Fail ("Khong thay Java (apksigner can java). Chay 'flutter doctor -v' xem dong 'Java binary at: ...\bin\java', " +
        "roi dat: setx JAVA_HOME ""<thu muc truoc \bin>"" va mo cua so moi.")
}
$env:JAVA_HOME = $javaHome
$env:Path = (Join-Path $javaHome 'bin') + ';' + $env:Path
Write-Host "   Java: $javaHome"

$AbiApks = [ordered]@{}

# ── 1. Build ────────────────────────────────────────────────────────────────────────────────────────────────────
if (-not $Apk) {
    Step 'Build APK release (arm + arm64, universal - khong split-per-abi)'
    # Tu chon so phien ban: neu so trong pubspec.yaml khong lon hon ban dang phat tren may chu -> dung so ke tiep.
    # Chi truyen cho 'flutter build' (--build-name/--build-number), khong sua pubspec.yaml -> git pull khong bi xung dot.
    $buildArgs = @()
    $pubLine = Get-Content -Encoding UTF8 (Join-Path $AppDir 'pubspec.yaml') | Where-Object { $_ -match '^version:\s*\S+' } | Select-Object -First 1
    if ($pubLine -and ($pubLine -match '^version:\s*(\d+)\.(\d+)\.(\d+)[^+\s]*\+(\d+)')) {
        $pubName = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
        $pubBuild = [long]$Matches[4]
        $srvVc = 0; $srvName = $null
        try {
            $r = Invoke-WebRequest -Uri "$($Server.TrimEnd('/'))/api/v1/app-updates/android/latest" -UseBasicParsing
            $text = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { [string]$r.Content }
            $d = ($text | ConvertFrom-Json).PSObject.Properties['data']
            if ($d -and $d.Value) {
                $srvVc = [long]$d.Value.versionCode
                if ("$($d.Value.versionName)" -match '^(\d+)\.(\d+)\.(\d+)') { $srvName = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])" }
            }
        } catch {
            Write-Host "  (khong hoi duoc ban dang phat tren may chu: $($_.Exception.Message) - dung so trong pubspec.yaml)" -ForegroundColor Yellow
        }
        if ($srvVc -ge ($pubBuild + $VersionCodeOffset)) {
            $newBuild = $srvVc - $VersionCodeOffset + 1
            $base = if ($srvName -and $srvName -ge $pubName) { $srvName } else { $pubName }
            $newName = if ($srvName -and $srvName -ge $pubName) { "$($base.Major).$($base.Minor).$($base.Build + 1)" } else { "$pubName" }
            Write-Host "  May chu dang phat versionCode $srvVc >= pubspec ($pubName+$pubBuild) -> tu dung $newName+$newBuild (versionCode $($newBuild + $VersionCodeOffset))" -ForegroundColor Yellow
            $buildArgs = @('--build-name', $newName, '--build-number', "$newBuild")
        }
    }
    $apkOut = Join-Path $AppDir 'build\app\outputs\flutter-apk'
    if (Test-Path $apkOut) { Get-ChildItem $apkOut -Filter 'app-*release.apk' -File | Remove-Item -Force } # khong lan APK cu
    Push-Location $AppDir
    try {
        & $flutter build apk --release --target-platform android-arm,android-arm64 @buildArgs
        if ($LASTEXITCODE -ne 0) { Fail 'flutter build that bai (xem loi phia tren; thieu khoa ky -> xem docs/android-release.md).' }
        if (-not $NoSplit) {
            # APK rieng tung ABI (~40% nhe hon universal), cung versionCode (build.gradle.kts bo phan cong ABIx1000 cua Flutter)
            Step 'Build APK theo ABI (arm64-v8a, armeabi-v7a)'
            & $flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64 @buildArgs
            if ($LASTEXITCODE -ne 0) { Fail 'flutter build --split-per-abi that bai (xem loi phia tren).' }
        }
    } finally { Pop-Location }
    $Apk = Join-Path $apkOut 'app-release.apk'
    if (-not $NoSplit) {
        foreach ($abi in 'arm64-v8a', 'armeabi-v7a') {
            $p = Join-Path $apkOut "app-$abi-release.apk"
            if (-not (Test-Path $p)) { Fail "Khong thay APK $abi sau khi build: $p" }
            $AbiApks[$abi] = $p
        }
    }
}
if (-not (Test-Path $Apk)) { Fail "Khong thay APK: $Apk" }
$Apk = (Resolve-Path $Apk).Path

# ── 2. Kiem tra chu ky / package / version ─────────────────────────────────────────────────────────────────────
Step 'Kiem tra chu ky'
# Lenh native ghi canh bao ra stderr: tren PowerShell 5.1, 'Stop' + 2>&1 bien canh bao thanh loi dung script -> tam dung 'Continue'
function Invoke-Native([scriptblock]$Cmd) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { return (& $Cmd 2>&1 | ForEach-Object { "$_" }) } finally { $ErrorActionPreference = $old }
}
# Kiem tra mot APK: chu ky = fingerprint da duyet, dung package; tra ve versionCode/versionName/size/sha256/native-code
function Test-Apk([string]$Path) {
    $certOut = (Invoke-Native { & $apksigner verify --print-certs $Path }) -join "`n"
    if ($LASTEXITCODE -ne 0) { Fail "apksigner verify that bai ($Path):`n$certOut" }
    $signers = @([regex]::Matches($certOut, 'Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})') |
        ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
    if ($signers.Count -ne 1) { Fail "APK co $($signers.Count) signer: $($signers -join ', ')" }
    $cert = $signers[0]
    if ($cert -ne $expected) { Fail "Chung chi ky $cert khac fingerprint da duyet $expected - KHONG phat (nguoi dung cu se khong cai de duoc)." }

    $lines = @(Invoke-Native { & $aapt2 dump badging $Path })
    $badging = $lines | Where-Object { $_ -like 'package:*' } | Select-Object -First 1
    if (-not $badging) { Fail "aapt2 khong doc duoc APK $Path" }
    $m = [regex]::Match([string]$badging, "^package: name='([^']+)' versionCode='(\d+)' versionName='([^']*)'")
    if (-not $m.Success) { Fail "Khong doc duoc package/version tu: $badging" }
    if ($m.Groups[1].Value -ne $Package) { Fail "Package $($m.Groups[1].Value) khac $Package" }
    $native = @($lines | Where-Object { $_ -like 'native-code:*' } | ForEach-Object { [regex]::Matches($_, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value } })
    $size = (Get-Item $Path).Length
    if ($size -gt $MaxBytes) { Fail "APK $size byte vuot gioi han $MaxBytes (Cloudflare chan upload > 100 MB)" }
    return [pscustomobject]@{
        Path = $Path; Cert = $cert; VersionCode = [long]$m.Groups[2].Value; VersionName = $m.Groups[3].Value
        Size = $size; Sha = (Get-FileHash -Algorithm SHA256 $Path).Hash.ToLowerInvariant(); Native = $native
    }
}

$main = Test-Apk $Apk
$vc = $main.VersionCode
$vn = $main.VersionName
$size = $main.Size
$sha = $main.Sha
Write-Host "  package=$Package versionName=$vn versionCode=$vc size=$size"
Write-Host "  cert=$($main.Cert)"
Write-Host "  sha256=$sha"

$out = Join-Path $Root 'dist\android'
New-Item -ItemType Directory -Force $out | Out-Null
$named = Join-Path $out "LinTin-$vn-$vc.apk"
if ($Apk -ne $named) { Copy-Item $Apk $named -Force }
[IO.File]::WriteAllText("$named.sha256", "$sha  LinTin-$vn-$vc.apk`n")
Write-Host "  artifact: $named"

$artifacts = @()
foreach ($abi in $AbiApks.Keys) {
    $a = Test-Apk $AbiApks[$abi]
    # Moi APK cua mot dot phat phai cung versionCode/versionName: may da cai APK ABI van cai de duoc ban universal sau va nguoc lai
    if ($a.VersionCode -ne $vc -or $a.VersionName -ne $vn) { Fail "APK $abi co version $($a.VersionName)/$($a.VersionCode) khac universal $vn/$vc" }
    if ($a.Native.Count -ne 1 -or $a.Native[0] -ne $abi) { Fail "APK $abi chua native-code: $($a.Native -join ', ')" }
    $abiNamed = Join-Path $out "LinTin-$vn-$vc-$abi.apk"
    Copy-Item $a.Path $abiNamed -Force
    [IO.File]::WriteAllText("$abiNamed.sha256", "$($a.Sha)  LinTin-$vn-$vc-$abi.apk`n")
    $pct = [int](100 - 100 * $a.Size / $size)
    Write-Host "  $abi : size=$($a.Size) (nhe hon universal $pct%) sha256=$($a.Sha)"
    $artifacts += [pscustomobject]@{ Abi = $abi; Path = $abiNamed; Size = $a.Size; Sha = $a.Sha }
}

if ($DryRun) {
    Write-Host '[OK] Dry run: APK hop le, chua gui len may chu.' -ForegroundColor Green
    exit 0
}

# ── 3. Dua len may chu ─────────────────────────────────────────────────────────────────────────────────────────
if ($Server -notmatch '^https://' -and $Server -notmatch '^http://(localhost|127\.0\.0\.1)([:/]|$)') { Fail "May chu phai dung HTTPS: $Server" }
$api = "$Server/api/v1/app-updates/android"

# Set-StrictMode bao loi khi doc thuoc tinh khong ton tai (VD loi mang khong co .Response) -> kiem tra truoc khi doc
function Get-Prop($obj, [string]$name) {
    if ($null -eq $obj) { return $null }
    $p = $obj.PSObject.Properties[$name]
    if ($p) { return $p.Value } else { return $null }
}

function Get-ErrorMessage($err) {
    $body = $null
    $details = Get-Prop $err 'ErrorDetails'
    $resp = Get-Prop $err.Exception 'Response'
    $status = $null
    if ($resp) { $code = Get-Prop $resp 'StatusCode'; if ($null -ne $code) { $status = "HTTP $([int]$code)" } }
    if ($details -and (Get-Prop $details 'Message')) { $body = $details.Message }
    elseif ($resp -is [System.Net.WebResponse]) {
        try { $body = (New-Object IO.StreamReader($resp.GetResponseStream())).ReadToEnd() } catch { }
    }
    $msg = $err.Exception.Message
    if ($body) {
        $msg = $body
        try {
            $j = $body | ConvertFrom-Json
            $e = Get-Prop $j 'error'
            if ($e -and (Get-Prop $e 'message')) { $msg = $e.message }
        } catch { }
    }
    if ($status) { return "$status - $msg" } else { return $msg }
}

# Goi API: body la chuoi JSON (gui dang byte UTF-8 de giu dau tieng Viet tren PowerShell 5.1) hoac file APK
function Invoke-Api([string]$Method, [string]$Url, [string]$Json = $null, [string]$File = $null, [string]$Token = $null) {
    $headers = @{}
    if ($Token) { $headers['Authorization'] = "Bearer $Token" }
    $p = @{ Method = $Method; Uri = $Url; Headers = $headers; UseBasicParsing = $true }
    # [string] bien `$null thanh '' -> chi gan Body khi thuc su co JSON (GET kem Body bi .NET tu choi)
    if ($Json) { $p.Body = [Text.Encoding]::UTF8.GetBytes($Json); $p.ContentType = 'application/json; charset=utf-8' }
    if ($File) { $p.InFile = $File; $p.ContentType = 'application/vnd.android.package-archive' }
    try {
        $r = Invoke-WebRequest @p
        $text = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { [string]$r.Content }
        return ($text | ConvertFrom-Json)
    } catch {
        Fail "$Method $Url -> $(Get-ErrorMessage $_)"
    }
}

Step "Ban dang phat tren $Server"
$latest = Invoke-Api GET "$api/latest"
$latestData = Get-Prop $latest 'data'
$cur = if ($latestData) { [long](Get-Prop $latestData 'versionCode') } else { 0 }
Write-Host "  latest versionCode=$cur"
if ($vc -le $cur) { Fail "versionCode $vc phai lon hon ban dang phat $cur - tang so build trong pubspec.yaml (hoac build lai, script tu chon so)" }

$token = $env:LINTIN_ACCESS_TOKEN
if (-not $token) {
    $login = $env:LINTIN_ADMIN_LOGIN
    if (-not $login) { $login = Read-Host 'Tai khoan quan tri' }
    $pass = $env:LINTIN_ADMIN_PASSWORD
    if (-not $pass) {
        $sec = Read-Host 'Mat khau' -AsSecureString
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $pass = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }
    $auth = Invoke-Api POST "$Server/api/v1/auth/login" -Json (@{ login = $login; password = $pass } | ConvertTo-Json -Compress)
    Remove-Variable pass
    $token = Get-Prop (Get-Prop $auth 'data') 'accessToken'
    if (-not $token) { Fail 'Dang nhap that bai' }
}

Step "Khai bao ban $vn ($vc)"
$meta = [ordered]@{
    versionCode = $vc; versionName = $vn; sizeBytes = $size; sha256 = $sha; releaseNotes = $(if ($Notes) { $Notes } else { $null })
    artifacts = @($artifacts | ForEach-Object { [ordered]@{ abi = $_.Abi; sizeBytes = $_.Size; sha256 = $_.Sha } })
}
Invoke-Api POST "$api/releases" -Json ($meta | ConvertTo-Json -Compress -Depth 5) -Token $token | Out-Null

Step 'Tai APK universal len'
$rel = Invoke-Api PUT "$api/releases/$vc/apk" -File $Apk -Token $token
foreach ($a in $artifacts) {
    Step "Tai APK $($a.Abi) len"
    $rel = Invoke-Api PUT "$api/releases/$vc/apk?abi=$($a.Abi)" -File $a.Path -Token $token
}
$relData = Get-Prop $rel 'data'
$fileName = Get-Prop $relData 'fileName'
if (-not $fileName) { Fail 'May chu khong tra ve ten file APK' }

# Thu tai tung tep qua URL cong khai (qua Cloudflare neu co) truoc khi cong bo
$checks = @([pscustomobject]@{ Label = 'universal'; File = $fileName; Sha = $sha })
foreach ($sa in @(Get-Prop $relData 'artifacts')) {
    if (-not $sa) { continue }
    $want = $artifacts | Where-Object { $_.Abi -eq (Get-Prop $sa 'abi') } | Select-Object -First 1
    if ($want) { $checks += [pscustomobject]@{ Label = $want.Abi; File = (Get-Prop $sa 'fileName'); Sha = $want.Sha } }
}
if ($checks.Count -ne 1 + $artifacts.Count) { Fail "May chu tra ve $($checks.Count - 1)/$($artifacts.Count) APK theo ABI" }
foreach ($c in $checks) {
    Step "Thu tai $($c.Label) tu URL cong khai va doi chieu SHA-256"
    $u = "$Server/downloads/android/$vc/$($c.File)"
    $tmp = [IO.Path]::GetTempFileName()
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $r = $null
        try { $r = Invoke-WebRequest -Uri $u -OutFile $tmp -UseBasicParsing -PassThru } catch { Fail "Khong tai duoc $u -> $(Get-ErrorMessage $_)" }
        $sw.Stop()
        $got = (Get-FileHash -Algorithm SHA256 $tmp).Hash.ToLowerInvariant()
        $cache = if ($r -and $r.Headers['cf-cache-status']) { " cf-cache=$($r.Headers['cf-cache-status'])" } else { '' }
        Write-Host ("  {0:N1} MB trong {1:N1} giay{2}" -f ((Get-Item $tmp).Length / 1MB), $sw.Elapsed.TotalSeconds, $cache)
    } finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
    if ($got -ne $c.Sha) { Fail "Tai ve $($c.Label) sai SHA-256 ($got) - chua cong bo" }
}
$url = "$Server/downloads/android/$vc/$fileName"

Step 'Cong bo'
Invoke-Api POST "$api/releases/$vc/publish" -Token $token | Out-Null
$now = Invoke-Api GET "$api/latest"
$nowVc = Get-Prop (Get-Prop $now 'data') 'versionCode'
if ([long]$nowVc -ne $vc) { Fail "Manifest latest = $nowVc, khong phai $vc" }
Write-Host "[OK] Da phat LinTin $vn ($vc): $url" -ForegroundColor Green
