# 確認用: 作ったばかりの MSI(-Msi)へ，公開済みの版(-From)の「更新を確認」と同じ引数・同じ場所から更新し，
# 尋ねずに再起動しないこと，再起動の確認が出ること，日本語が打てることを確かめて，削除する
param([Parameter(Mandatory = $true)][string]$Msi, [Parameter(Mandatory = $true)][string]$Expected, [Parameter(Mandatory = $true)][string[]]$From, [Parameter(Mandatory = $true)][string]$Work, [string]$Part = 'update')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
New-Item -ItemType Directory -Force $Work | Out-Null
$install = Join-Path $env:ProgramFiles 'Hajime'
$program = Join-Path $Work 'wpf_clear.exe'
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll (Join-Path $PSScriptRoot 'wpf_clear.cs') | Out-Host
if ($LASTEXITCODE -ne 0) { throw '試験のアプリを作れません' }
$bad = @()
function Check([bool]$Condition, [string]$Message) { if ($Condition) { Write-Host "ok: $Message" } else { Write-Host "だめ: $Message"; $script:bad += $Message } }
function Get-Engine { @(Get-Process -Name hajime-engine, hajime-engine-host -ErrorAction SilentlyContinue | ForEach-Object { $_.Path }) -join ',' }
function Wait-Typing {
    foreach ($attempt in 1..20) {
        $text = ''
        foreach ($line in @(& $program 'kana')) { $parts = $line -split "`t", 2; if ($parts[0] -eq '確定した') { $text = $parts[1] } }
        if ($text -match '今日') { Write-Host "    打てた($attempt 回目): $text"; return $true }
        Start-Sleep 5
    }
    $false
}
function Set-Language {
    Set-Content "$Work\language.ps1" "`$list = New-WinUserLanguageList ja-JP`n`$list[0].InputMethodTips.Add('0411:{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}{240DDA33-3137-46F6-86E5-B7EB79B110F4}')`nSet-WinUserLanguageList `$list -Force"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Work\language.ps1" | Out-Host
}
function Finish { if ($bad) { throw "だめ $($bad.Count) 件: $($bad -join '，')" }; Write-Host "ok: $Part の確かめを終えました"; exit 0 }
function Get-Installed {
    Get-ChildItem 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall' | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { "$($_.DisplayName)" -like 'Hajime*' -and $_.PSChildName -like '{*}' }
}
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public class Dialog { public IntPtr Window; public uint Process; public string Title; public string Text; public string Rect; public string Buttons; }
public static class Dialogs {
    delegate bool Enum(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Enum callback, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Enum callback, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr window, uint message, IntPtr first, IntPtr second);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out RECT rect);
    static string Class(IntPtr window) { var s = new StringBuilder(64); GetClassNameW(window, s, 64); return s.ToString(); }
    static string Name(IntPtr window) { var s = new StringBuilder(8192); GetWindowTextW(window, s, 8192); return s.ToString(); }
    static string Place(IntPtr window) { RECT r; GetWindowRect(window, out r); return r.L + "," + r.T + "-" + r.R + "," + r.B; }
    public static List<Dialog> Find() {
        var found = new List<Dialog>();
        EnumWindows((window, data) => {
            if (!IsWindowVisible(window) || Class(window) != "#32770") return true;
            uint process; GetWindowThreadProcessId(window, out process);
            var text = new StringBuilder(); var buttons = new StringBuilder();
            EnumChildWindows(window, (child, unused) => {
                string kind = Class(child);
                if (kind == "Static") text.Append(Name(child)).Append(" ");
                if (kind == "Button") buttons.Append(GetDlgCtrlID(child)).Append(":").Append(Name(child)).Append("(").Append(Place(child)).Append(") ");
                return true;
            }, IntPtr.Zero);
            found.Add(new Dialog { Window = window, Process = process, Title = Name(window), Text = text.ToString().Trim(), Rect = Place(window), Buttons = buttons.ToString().Trim() });
            return true;
        }, IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int how);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    // 題か窓の種類に name を含むウィンドウを最小にする(確認用の機械の常駐の画面を，手前から外す)
    public static int Minimize(string name) {
        int count = 0;
        EnumWindows((window, data) => { if (IsWindowVisible(window) && Name(window).Contains(name)) { ShowWindow(window, 6); count++; } return true; }, IntPtr.Zero);
        return count;
    }
    public static bool Raise(string name) {
        bool raised = false;
        EnumWindows((window, data) => { if (IsWindowVisible(window) && Name(window).Contains(name)) { ShowWindow(window, 9); raised = SetForegroundWindow(window); } return true; }, IntPtr.Zero);
        return raised;
    }
    public static void Close(IntPtr window) { PostMessageW(window, 0x0010, IntPtr.Zero, IntPtr.Zero); }
    public static string Front() { return Name(GetForegroundWindow()); }
    public static bool Press(IntPtr window, int id) { var button = GetDlgItem(window, id); return button != IntPtr.Zero && PostMessageW(button, 0x00F5, IntPtr.Zero, IntPtr.Zero); }
}
'@
function Save-Screen([string]$Name) {
    $bounds = [Windows.Forms.SystemInformation]::VirtualScreen
    $image = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    [Drawing.Graphics]::FromImage($image).CopyFromScreen($bounds.Location, [Drawing.Point]::Empty, $bounds.Size)
    $image.Save((Join-Path $Work "$Name.png")); $image.Dispose()
}


# 初期設定が，ログオンのときに出るか(ログオンのときに動く登録をそのまま動かし，ウィンドウが出るかを見る．出たら閉じる)
$userKey = 'HKCU:\Software\haji.men\IME'; $machineKey = 'HKLM:\Software\haji.men\IME'
function Get-InstallId { (Get-ItemProperty $machineKey -ErrorAction SilentlyContinue).InstallId }
function Set-UserMark([string]$Name) { if (-not (Test-Path $userKey)) { New-Item -Force $userKey | Out-Null }; Set-ItemProperty $userKey -Name $Name -Value 1 -Type DWord }
function Test-Wizard([string]$Name) {
    Get-Process hajime-settings -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 1
    $command = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').'Hajime Setup'
    if (-not $command) { Write-Host '    ログオンのときの登録が無い'; return $false }
    $file, $rest = ($command -split '" ', 2); $started = Start-Process $file.Trim('"') -ArgumentList $rest -PassThru
    Start-Sleep 12; $started.Refresh(); $shown = -not $started.HasExited -and $started.MainWindowHandle -ne 0
    Save-Screen $Name
    if (-not $started.HasExited) { Stop-Process -Id $started.Id -Force -ErrorAction SilentlyContinue }
    return $shown
}

$Msi = (Resolve-Path $Msi).Path; Write-Host "MSI $((Get-FileHash $Msi).Hash.ToLower()) $((Get-Item $Msi).Length)"
$arguments = @{ 'v0.4.4' = @('/passive', '/promptrestart', 'MSIRESTARTMANAGERCONTROL=Disable'); 'v0.4.19' = @('/passive', '/promptrestart', 'MSIRESTARTMANAGERCONTROL=Disable'); 'v0.4.20' = @('/passive', '/norestart', 'MSIRESTARTMANAGERCONTROL=Disable') }
if ($Part -ne 'update') { $From = @() }
foreach ($version in $From) {
    if (-not $arguments[$version]) { throw "$version の更新の引数を書いていない" }
    Write-Host "== $version から"
    gh release download $version -p '*.msi' -D "$Work\base-$version"; if ($LASTEXITCODE -ne 0) { throw '前の版を取れません' }
    $base = (Get-ChildItem "$Work\base-$version" -Filter *.msi | Select-Object -First 1).FullName
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$base`"", '/qn', '/norestart' -PassThru -Wait
    if ($process.ExitCode -notin 0, 3010) { throw "前の版が入りません ($($process.ExitCode))" }
    Set-Language
    Start-Sleep 20
    Check (Wait-Typing) "$version で打てる"
    Remove-Item $userKey -Recurse -Force -ErrorAction SilentlyContinue; # 前の版で初期設定を終えた利用者．番号を書く版(0.4.20 から)では，印の名前に番号が付く
    $before = Get-InstallId; Set-UserMark $(if ($before) { "SetupCompleted.$($before -replace '[^0-9A-Za-z]')" } else { 'SetupCompleted' })
    $updates = Join-Path $env:LOCALAPPDATA 'haji.men\IME\updates'; New-Item -ItemType Directory -Force $updates | Out-Null
    $copy = (Copy-Item $Msi $updates -PassThru -Force).FullName
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process msiexec.exe -ArgumentList (@('/i', "`"$copy`"") + $arguments[$version] + @('/l*v', "`"$Work\update-$version.log`"")) -PassThru; $null = $process.Handle
    if (-not $process.WaitForExit(900000)) { throw 'インストーラーが終わらない' }
    Write-Host "    インストーラーは $([int]$clock.Elapsed.TotalSeconds) 秒で終わった ($($process.ExitCode))"
    Start-Sleep 15
    Check ($process.ExitCode -eq 3010) "$version から: 再起動が要ることだけを返し，機械は動き続けている"
    $question = @([Dialogs]::Find() | Where-Object { (Get-Process -Id $_.Process -ErrorAction SilentlyContinue).ProcessName -eq 'hajime-settings' })
    Save-Screen "question-$version"
    Check ($question.Count -eq 1) "$version から: 再起動の確認が 1 つ出ている ($($question.Title -join ','))"
    foreach ($dialog in $question) { [Dialogs]::Close($dialog.Window) }
    $now = @(Get-Installed); Check ($now.Count -eq 1 -and $now[0].DisplayVersion -eq $Expected) "$version から: $Expected になった ($($now.DisplayVersion -join ' '))"
    Start-Sleep 5
    Check ((Get-Engine) -eq "$install\app\$Expected\hajime-engine.exe") "$version から: 新しい版のエンジンだけが動いている ($(Get-Engine))"
    Check (Wait-Typing) "$version から: 更新のあと，日本語が打てる"
    Check ((Get-InstallId) -eq $(if ($before) { $before } else { 'upgraded' })) "$version から: 更新では，入れたときの番号を新しくしない ($before → $(Get-InstallId))"
    Check (-not (Test-Wizard "wizard-after-$version")) "$version から: 更新のあとは，初期設定が出ない"
    $process = Start-Process msiexec.exe -ArgumentList '/x', @(Get-Installed)[0].PSChildName, '/qn', '/norestart' -PassThru -Wait
    Check ($process.ExitCode -in 0, 3010 -and @(Get-Installed).Count -eq 0) "$version から: 削除した ($($process.ExitCode))"
    Start-Sleep 5
}
if ($Part -eq 'update') { Finish }
Set-UserMark 'SetupCompleted' # 前に入れていて，初期設定を終えた利用者(アンインストールしても残る)
if ($Part -eq 'again') {
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Msi`"", '/qn', '/norestart' -PassThru -Wait
    $first = Get-InstallId; Check ($process.ExitCode -in 0, 3010 -and $first -match '\d') "入れた: 番号がある ($first，$($process.ExitCode))"
    Check (Test-Wizard 'wizard-reinstalled') '済ませた印が残っていても，入れ直したら初期設定が出る'
    Set-UserMark "SetupCompleted.$($first -replace '[^0-9A-Za-z]')"
    Check (-not (Test-Wizard 'wizard-completed')) '初期設定を済ませると，次からは出ない'
    $process = Start-Process msiexec.exe -ArgumentList '/x', @(Get-Installed)[0].PSChildName, '/qn', '/norestart' -PassThru -Wait
    Check ($process.ExitCode -in 0, 3010 -and -not (Get-InstallId)) "アンインストールすると，番号が消える ($($process.ExitCode))"
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Msi`"", '/qn', '/norestart' -PassThru -Wait
    $second = Get-InstallId; Check ($process.ExitCode -in 0, 3010 -and $second -and $second -ne $first) "もう一度入れ直すと，番号が変わる ($second)"
    Check (Test-Wizard 'wizard-again') 'もう一度入れ直しても，初期設定が出る'
    Finish
}
# 初めて入れる(ふつうの画面．ダブルクリックと同じ)．画面を撮りながら，ボタンのあるウィンドウを順に押して進み，終わりに再起動を尋ねるかを見る
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$clock = [Diagnostics.Stopwatch]::StartNew(); $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Msi`"", '/l*v', "`"$Work\first-install.log`"" -PassThru; $null = $process.Handle; $asked = $false; $seen = @{}; $shot = 0
while ($clock.Elapsed.TotalMinutes -lt 12 -and -not $process.HasExited -and -not ($asked -and $clock.Elapsed.TotalSeconds -gt $askedAt + 15)) {
    $root = [Windows.Automation.AutomationElement]::RootElement
    foreach ($window in $root.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
        try {
            $name = (Get-Process -Id $window.Current.ProcessId).ProcessName
            if ($name -ne 'msiexec') { continue }
            $buttons = @($window.FindAll('Descendants', (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button))))
            $text = @($window.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name }) -join ' / '
            $key = "$($window.Current.Name)|$($buttons.Count)|$($text.Length)"
            if (-not $seen[$key]) { $seen[$key] = $true; $shot++; Write-Host "    $([int]$clock.Elapsed.TotalSeconds) 秒 [$($window.Current.Name)] $($text.Substring(0, [Math]::Min(200, $text.Length)))"; Save-Screen "first-install-$shot" }
            if ($text -match '再起動|restart') {
                if (-not $asked) { $askedAt = $clock.Elapsed.TotalSeconds }; $asked = $true; $no = $buttons | Where-Object { $_.Current.Name -match 'いいえ|No|後で|Later' } | Select-Object -First 1
                if ($no) { $no.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
            }
        } catch { }
    }
    Start-Sleep 1
}
if (-not $process.HasExited) { Save-Screen 'first-install-left'; Get-Process | Where-Object MainWindowTitle | ForEach-Object { Write-Host "    残っている画面: $($_.ProcessName) [$($_.MainWindowTitle)]" }; Get-Content "$Work\first-install.log" -Tail 12 | Write-Host }
Check $asked "初めて入れるとき: 終わりに再起動を尋ねた ($([int]$clock.Elapsed.TotalSeconds) 秒，$($process.ExitCode))"
Set-Language; Start-Sleep 20; Check (Wait-Typing) '初めて入れたあと，日本語が打てる'
Check (Test-Wizard 'wizard-first') '入れたあと，初期設定が出る'
if ($Part -eq 'kill') {
    # 再起動を尋ねる画面を，答えずに外から終わらせたら，機械が再起動するか(前の確かめが途中で切れた理由を調べる)
    Write-Host "画面を終わらせる $(Get-Date -Format HH:mm:ss)"
    Get-Process msiexec -ErrorAction SilentlyContinue | Where-Object MainWindowTitle | ForEach-Object { Write-Host "  $($_.Id) [$($_.MainWindowTitle)]"; Stop-Process -Id $_.Id -Force }
    foreach ($n in 1..3) { Start-Sleep 10; Write-Host "  動いている $(Get-Date -Format HH:mm:ss)" }
    $process = Start-Process msiexec.exe -ArgumentList '/x', @(Get-Installed)[0].PSChildName, '/qn', '/norestart' -PassThru -Wait
    Check ($process.ExitCode -in 0, 3010) "画面を閉じたあと，アンインストールできる ($($process.ExitCode)) $(Get-Date -Format HH:mm:ss)"
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Msi`"", '/qn', '/norestart' -PassThru -Wait
    Check ($process.ExitCode -in 0, 3010) "入れ直せる ($($process.ExitCode)) $(Get-Date -Format HH:mm:ss)"
    Check (Test-Wizard 'wizard-again') '入れ直したあと，初期設定が出る'
    foreach ($n in 1..12) { Start-Sleep 10; Write-Host "  動いている $(Get-Date -Format HH:mm:ss)" }
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074 } -MaxEvents 3 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $($_.TimeCreated) $($_.Message)" }
}
Finish
