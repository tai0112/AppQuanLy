<#
  Công cụ phát hành bản cập nhật Android LinTin (giao diện cửa sổ).
  Mở bằng PhatHanhAndroid.bat ở thư mục gốc. Chạy scripts\publish-android.ps1 ở tiến trình nền, hiện nhật ký trực tiếp.
  Mật khẩu chỉ truyền cho tiến trình con qua biến môi trường, không lưu ra đĩa. Chỉ ghi nhớ máy chủ + tài khoản.
#>
$ErrorActionPreference = 'Stop'
$consoleHwnd = [IntPtr]::Zero
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
try {
    Add-Type -Namespace LinTin -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
    [void][LinTin.Win]::SetProcessDPIAware()
    # PhatHanhAndroid.bat mở kèm cửa sổ console: ẩn đi, chỉ để lại giao diện (lỗi khởi động vẫn hiện ở console)
    $consoleHwnd = [LinTin.Win]::GetConsoleWindow()
    if ($consoleHwnd -ne [IntPtr]::Zero) { [void][LinTin.Win]::ShowWindow($consoleHwnd, 0) }
} catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

try {
$Root = Split-Path -Parent $PSScriptRoot
$PublishScript = Join-Path $PSScriptRoot 'publish-android.ps1'
$DistDir = Join-Path $Root 'dist\android'
$CfgPath = Join-Path $env:APPDATA 'LinTin\publish-tool.json'
$DefaultServer = 'https://api.lehuutai.xyz'
$VersionCodeOffset = 2000 # khớp app/android/app/build.gradle.kts

# ── Cấu hình nhớ lần trước (không có mật khẩu) ─────────────────────────────────────────────────────────────────
$cfg = @{ server = $DefaultServer; login = '' }
if (Test-Path $CfgPath) {
    try {
        $j = Get-Content -Raw -Encoding UTF8 $CfgPath | ConvertFrom-Json
        if ($j.server) { $cfg.server = [string]$j.server }
        if ($j.login) { $cfg.login = [string]$j.login }
    } catch { }
}
function Save-Config {
    try {
        $dir = Split-Path -Parent $CfgPath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
        $data = @{ server = $txtServer.Text.Trim(); login = $txtLogin.Text.Trim() } | ConvertTo-Json
        [IO.File]::WriteAllText($CfgPath, $data, (New-Object Text.UTF8Encoding $false))
    } catch { }
}

function Get-PubspecVersion {
    $p = Join-Path $Root 'app\pubspec.yaml'
    if (-not (Test-Path $p)) { return $null }
    $line = Get-Content -Encoding UTF8 $p | Where-Object { $_ -match '^version:\s*(\S+)' } | Select-Object -First 1
    if ($line -and ($line -match '^version:\s*([^+\s]+)\+(\d+)')) {
        return "$($Matches[1])  (versionCode $([int]$Matches[2] + $VersionCodeOffset))"
    }
    return $null
}

function Get-NewestApk {
    if (-not (Test-Path $DistDir)) { return '' }
    $f = Get-ChildItem $DistDir -Filter '*.apk' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) { return $f.FullName } else { return '' }
}

# ── Giao diện ───────────────────────────────────────────────────────────────────────────────────────────────────
$font = New-Object System.Drawing.Font('Segoe UI', 10)
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Phát hành bản cập nhật Android - LinTin'
$form.Font = $font
$form.StartPosition = 'CenterScreen'
$scale = 1.0
try { $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $scale = $g.DpiX / 96.0; $g.Dispose() } catch { }
$form.Size = New-Object System.Drawing.Size([int](900 * $scale), [int](760 * $scale))
$form.MinimumSize = New-Object System.Drawing.Size([int](700 * $scale), [int](600 * $scale))

$grid = New-Object System.Windows.Forms.TableLayoutPanel
$grid.Dock = 'Fill'
$grid.Padding = New-Object System.Windows.Forms.Padding(12)
$grid.ColumnCount = 2
[void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
[void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$form.Controls.Add($grid)

function New-Label([string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.AutoSize = $true
    $l.Anchor = 'Left'
    $l.Margin = New-Object System.Windows.Forms.Padding(0, 6, 12, 6)
    return $l
}
function New-TextBox {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Dock = 'Fill'
    $t.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    return $t
}
function Add-Row($label, $control, [System.Windows.Forms.SizeType]$sizeType = [System.Windows.Forms.SizeType]::AutoSize, [float]$height = 0) {
    $row = $grid.RowCount
    $grid.RowCount = $row + 1
    if ($sizeType -eq [System.Windows.Forms.SizeType]::AutoSize) {
        [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    } else {
        [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle($sizeType, $height)))
    }
    if ($null -ne $label) { $grid.Controls.Add((New-Label $label), 0, $row) }
    if ($null -eq $label) { $grid.Controls.Add($control, 0, $row); $grid.SetColumnSpan($control, 2) }
    else { $grid.Controls.Add($control, 1, $row) }
}

$txtServer = New-TextBox; $txtServer.Text = $cfg.server
Add-Row 'Máy chủ' $txtServer

$txtLogin = New-TextBox; $txtLogin.Text = $cfg.login
Add-Row 'Tài khoản' $txtLogin

$txtPass = New-TextBox; $txtPass.UseSystemPasswordChar = $true
Add-Row 'Mật khẩu' $txtPass

$lblVersion = New-Label ''
$pv = Get-PubspecVersion
$lblVersion.Text = if ($pv) { "$pv  - theo app\pubspec.yaml; khi build, nếu máy chủ đã có số này thì tự dùng số kế tiếp" } else { 'Không đọc được app\pubspec.yaml' }
Add-Row 'Phiên bản' $lblVersion

$srcPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$srcPanel.AutoSize = $true
$srcPanel.Dock = 'Fill'
$srcPanel.Margin = New-Object System.Windows.Forms.Padding(0)
$rbBuild = New-Object System.Windows.Forms.RadioButton
$rbBuild.Text = 'Build bản mới từ mã nguồn'
$rbBuild.AutoSize = $true
$rbBuild.Checked = $true
$rbApk = New-Object System.Windows.Forms.RadioButton
$rbApk.Text = 'Dùng file APK có sẵn'
$rbApk.AutoSize = $true
$srcPanel.Controls.Add($rbBuild)
$srcPanel.Controls.Add($rbApk)
Add-Row 'Nguồn APK' $srcPanel

$apkPanel = New-Object System.Windows.Forms.TableLayoutPanel
$apkPanel.ColumnCount = 2
$apkPanel.RowCount = 1
$apkPanel.AutoSize = $true
$apkPanel.Dock = 'Fill'
$apkPanel.Margin = New-Object System.Windows.Forms.Padding(0)
[void]$apkPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
[void]$apkPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
$txtApk = New-TextBox
$txtApk.Text = Get-NewestApk
$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = 'Chọn...'
$btnBrowse.AutoSize = $true
$btnBrowse.Margin = New-Object System.Windows.Forms.Padding(8, 3, 0, 3)
$apkPanel.Controls.Add($txtApk, 0, 0)
$apkPanel.Controls.Add($btnBrowse, 1, 0)
Add-Row 'File APK' $apkPanel

$txtNotes = New-TextBox
$txtNotes.Multiline = $true
$txtNotes.ScrollBars = 'Vertical'
$txtNotes.AcceptsReturn = $true
Add-Row 'Ghi chú' $txtNotes ([System.Windows.Forms.SizeType]::Absolute) ([int](110 * $scale))

$actPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$actPanel.AutoSize = $true
$actPanel.Dock = 'Fill'
$actPanel.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 6)
$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text = 'Phát hành'
$btnRun.AutoSize = $true
$btnRun.Padding = New-Object System.Windows.Forms.Padding(16, 4, 16, 4)
$btnRun.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$btnStop = New-Object System.Windows.Forms.Button
$btnStop.Text = 'Dừng'
$btnStop.AutoSize = $true
$btnStop.Padding = New-Object System.Windows.Forms.Padding(12, 4, 12, 4)
$btnStop.Enabled = $false
$chkDry = New-Object System.Windows.Forms.CheckBox
$chkDry.Text = 'Chỉ kiểm tra (không đẩy lên máy chủ)'
$chkDry.AutoSize = $true
$chkDry.Margin = New-Object System.Windows.Forms.Padding(16, 8, 0, 0)
$actPanel.Controls.Add($btnRun)
$actPanel.Controls.Add($btnStop)
$actPanel.Controls.Add($chkDry)
Add-Row '' $actPanel

$log = New-Object System.Windows.Forms.RichTextBox
$log.Dock = 'Fill'
$log.ReadOnly = $true
$log.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 27)
$log.ForeColor = [System.Drawing.Color]::FromArgb(228, 228, 231)
$log.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$log.WordWrap = $false
Add-Row $null $log ([System.Windows.Forms.SizeType]::Percent) 100

$lblStatus = New-Label 'Sẵn sàng.'
Add-Row $null $lblStatus

$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($chkDry, 'Build/kiểm tra chữ ký, package, phiên bản nhưng không gửi gì lên máy chủ. Không cần mật khẩu.')

# ── Hành vi ─────────────────────────────────────────────────────────────────────────────────────────────────────
function Update-Source {
    $useApk = $rbApk.Checked
    $txtApk.Enabled = $useApk
    $btnBrowse.Enabled = $useApk
}
$rbBuild.Add_CheckedChanged({ Update-Source })
$rbApk.Add_CheckedChanged({ Update-Source })
Update-Source

$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'APK Android (*.apk)|*.apk'
    if (Test-Path $DistDir) { $dlg.InitialDirectory = $DistDir }
    if ($dlg.ShowDialog($form) -eq 'OK') { $txtApk.Text = $dlg.FileName }
})

function Add-Log([string]$line, [System.Drawing.Color]$color = [System.Drawing.Color]::Empty) {
    if ($color -eq [System.Drawing.Color]::Empty) {
        if ($line.Contains('[LOI]') -or $line -match '^(FAILURE|ERROR)') { $color = [System.Drawing.Color]::FromArgb(248, 113, 113) }
        elseif ($line.Contains('[OK]')) { $color = [System.Drawing.Color]::FromArgb(74, 222, 128) }
        elseif ($line.StartsWith('>>')) { $color = [System.Drawing.Color]::FromArgb(96, 165, 250) }
        else { $color = $log.ForeColor }
    }
    $log.SelectionStart = $log.TextLength
    $log.SelectionLength = 0
    $log.SelectionColor = $color
    $log.AppendText($line + "`r`n")
    $log.SelectionColor = $log.ForeColor
    $log.ScrollToCaret()
}

$script:proc = $null
$script:outTask = $null
$script:errTask = $null
$script:notesFile = $null
$script:dryRun = $false
$script:okLine = $null
$script:started = $null

function Set-Running([bool]$running) {
    foreach ($c in @($txtServer, $txtLogin, $txtPass, $rbBuild, $rbApk, $txtNotes, $chkDry, $btnRun)) { $c.Enabled = -not $running }
    if ($running) { $txtApk.Enabled = $false; $btnBrowse.Enabled = $false } else { Update-Source }
    $btnStop.Enabled = $running
    $form.UseWaitCursor = $false
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 150

function Read-Stream([ref]$taskRef, $reader) {
    while ($taskRef.Value -and $taskRef.Value.IsCompleted) {
        $line = $taskRef.Value.Result
        if ($null -eq $line) { $taskRef.Value = $null; break }
        if ($line.Contains('[OK]') -and $line -match '(https?://\S+)') { $script:okLine = $Matches[1] }
        Add-Log $line
        $taskRef.Value = $reader.ReadLineAsync()
    }
}

function Complete-Run {
    $timer.Stop()
    $code = $script:proc.ExitCode
    $elapsed = [int]((Get-Date) - $script:started).TotalSeconds
    $script:proc.Dispose()
    $script:proc = $null
    if ($script:notesFile) { Remove-Item $script:notesFile -Force -ErrorAction SilentlyContinue; $script:notesFile = $null }
    Set-Running $false
    if ($code -eq 0) {
        if ($script:dryRun) {
            $lblStatus.Text = "Kiểm tra xong ($elapsed giây): APK hợp lệ, chưa gửi lên máy chủ."
            $txtApk.Text = Get-NewestApk
        } else {
            $txtPass.Clear()
            $lblStatus.Text = "Đã phát hành ($elapsed giây)."
            $msg = 'Đã phát hành bản cập nhật. Người dùng vào Cài đặt -> Cập nhật ứng dụng để cài.'
            if ($script:okLine) { $msg += "`r`n`r`nLink tải: $($script:okLine)" }
            [void][System.Windows.Forms.MessageBox]::Show($form, $msg, 'Thành công', 'OK', 'Information')
        }
    } else {
        $lblStatus.Text = "Thất bại (mã $code) - xem dòng [LOI] trong nhật ký. Bản đang phát trên máy chủ giữ nguyên."
        [void][System.Windows.Forms.MessageBox]::Show($form, 'Phát hành thất bại. Xem dòng [LOI] (màu đỏ) trong nhật ký.', 'Lỗi', 'OK', 'Error')
    }
}

$timer.Add_Tick({
    if (-not $script:proc) { $timer.Stop(); return }
    Read-Stream ([ref]$script:outTask) $script:proc.StandardOutput
    Read-Stream ([ref]$script:errTask) $script:proc.StandardError
    if (-not $script:outTask -and -not $script:errTask -and $script:proc.HasExited) { Complete-Run }
    elseif ($script:proc) { $lblStatus.Text = "Đang chạy... $([int]((Get-Date) - $script:started).TotalSeconds) giây" }
})

function Quote([string]$s) { '"' + $s + '"' }

$btnRun.Add_Click({
    $server = $txtServer.Text.Trim().TrimEnd('/')
    $login = $txtLogin.Text.Trim()
    $pass = $txtPass.Text
    $notes = $txtNotes.Text.Trim()
    $dry = $chkDry.Checked

    if (-not (Test-Path $PublishScript)) { [void][System.Windows.Forms.MessageBox]::Show($form, "Không thấy $PublishScript", 'Lỗi', 'OK', 'Error'); return }
    if (-not $server) { [void][System.Windows.Forms.MessageBox]::Show($form, 'Nhập địa chỉ máy chủ.', 'Thiếu thông tin', 'OK', 'Warning'); return }
    if (-not $dry -and (-not $login -or -not $pass)) {
        [void][System.Windows.Forms.MessageBox]::Show($form, 'Nhập tài khoản và mật khẩu quản trị.', 'Thiếu thông tin', 'OK', 'Warning'); return
    }
    if ($rbApk.Checked -and -not (Test-Path $txtApk.Text.Trim())) {
        [void][System.Windows.Forms.MessageBox]::Show($form, 'Chọn file APK có sẵn.', 'Thiếu thông tin', 'OK', 'Warning'); return
    }
    if (-not $dry -and -not $notes) {
        $ans = [System.Windows.Forms.MessageBox]::Show($form, 'Chưa có ghi chú cho bản cập nhật. Vẫn phát hành?', 'Ghi chú', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
    }
    if (-not $dry) {
        $what = if ($rbApk.Checked) { [IO.Path]::GetFileName($txtApk.Text.Trim()) } else { "bản build mới (số phiên bản tự chọn)" }
        $ans = [System.Windows.Forms.MessageBox]::Show($form, "Phát hành $what lên $server cho người dùng?", 'Xác nhận', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
    }
    Save-Config

    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Quote $PublishScript), '-Server', (Quote $server))
    if ($notes) {
        $script:notesFile = Join-Path ([IO.Path]::GetTempPath()) ("lintin-notes-" + [guid]::NewGuid().ToString('N') + '.txt')
        [IO.File]::WriteAllText($script:notesFile, $notes, (New-Object Text.UTF8Encoding $true))
        $argList += @('-NotesFile', (Quote $script:notesFile))
    }
    if ($rbApk.Checked) { $argList += @('-Apk', (Quote $txtApk.Text.Trim())) }
    if ($dry) { $argList += '-DryRun' }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = $argList -join ' '
    $psi.WorkingDirectory = $Root
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['LINTIN_ADMIN_LOGIN'] = $login
    $psi.EnvironmentVariables['LINTIN_ADMIN_PASSWORD'] = $pass
    if ($psi.EnvironmentVariables.ContainsKey('LINTIN_ACCESS_TOKEN')) { $psi.EnvironmentVariables.Remove('LINTIN_ACCESS_TOKEN') }

    $log.Clear()
    $mode = if ($dry) { 'Kiểm tra (không gửi lên máy chủ)' } else { "Phát hành lên $server" }
    Add-Log "== $mode - $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')" ([System.Drawing.Color]::FromArgb(250, 204, 21))
    if (-not $rbApk.Checked) { Add-Log '   Build APK mất vài phút, cửa sổ vẫn đang chạy...' ([System.Drawing.Color]::FromArgb(161, 161, 170)) }

    try {
        $script:proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        Add-Log "[LOI] Không chạy được PowerShell: $($_.Exception.Message)"
        if ($script:notesFile) { Remove-Item $script:notesFile -Force -ErrorAction SilentlyContinue; $script:notesFile = $null }
        return
    }
    $script:proc.StandardInput.Close() # script không bao giờ chờ nhập từ bàn phím
    $script:outTask = $script:proc.StandardOutput.ReadLineAsync()
    $script:errTask = $script:proc.StandardError.ReadLineAsync()
    $script:dryRun = $dry
    $script:okLine = $null
    $script:started = Get-Date
    Set-Running $true
    $lblStatus.Text = 'Đang chạy...'
    $timer.Start()
})

function Stop-Run {
    if ($script:proc -and -not $script:proc.HasExited) {
        # dừng cả cây tiến trình (flutter, gradle) chứ không chỉ powershell
        & taskkill.exe /T /F /PID $script:proc.Id 2>&1 | Out-Null
        Add-Log '[LOI] Đã dừng theo yêu cầu.'
    }
}
$btnStop.Add_Click({
    $ans = [System.Windows.Forms.MessageBox]::Show($form, 'Dừng tiến trình đang chạy? Nếu đang tải APK lên, bản đang phát trên máy chủ vẫn giữ nguyên.', 'Dừng', 'YesNo', 'Warning')
    if ($ans -eq 'Yes') { Stop-Run }
})

$form.Add_FormClosing({
    param($src, $e)
    if ($script:proc -and -not $script:proc.HasExited) {
        $ans = [System.Windows.Forms.MessageBox]::Show($form, 'Đang chạy. Dừng và đóng cửa sổ?', 'Đóng', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Run
    }
    if ($script:notesFile) { Remove-Item $script:notesFile -Force -ErrorAction SilentlyContinue }
})

$form.Add_Shown({
    if ($txtLogin.Text) { [void]$txtPass.Focus() } else { [void]$txtLogin.Focus() }
})

[void]$form.ShowDialog()
} catch {
    try { if ($consoleHwnd -and $consoleHwnd -ne [IntPtr]::Zero) { [void][LinTin.Win]::ShowWindow($consoleHwnd, 5) } } catch { }
    [void][System.Windows.Forms.MessageBox]::Show("Lỗi công cụ phát hành:`r`n$($_.Exception.Message)`r`n`r`n$($_.InvocationInfo.PositionMessage)", 'LinTin', 'OK', 'Error')
    exit 1
}
