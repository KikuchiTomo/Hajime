# 確認用: 公開中の配布物だけを使い，前の版の「更新を確認」から新しい版を見つけて入れ，日本語を打ち，削除する．
# 画面から入れられなかったときは，記録したうえで，公開された MSI を直接入れて続ける
param([Parameter(Mandatory = $true)][string]$From, [Parameter(Mandatory = $true)][string]$Expected, [Parameter(Mandatory = $true)][string]$Work)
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

# 公開された配布物が，GitHub と haji.men で同じか
$site = 'https://haji.men/download'
$latest = Invoke-RestMethod "$site/latest.json" -Headers @{ 'Cache-Control' = 'no-cache' }
Write-Host "latest.json: $($latest.version) $($latest.files.windows) $($latest.sha256.windows)"
Check ($latest.version -eq $Expected) "latest.json の版が $Expected"
$sum = "$($latest.sha256.windows)".ToLower()
gh release download "v$Expected" -p '*.msi' -D "$Work\github"; if ($LASTEXITCODE -ne 0) { throw 'GitHub のリリースから取れません' }
$github = Get-ChildItem "$Work\github" -Filter *.msi | Select-Object -First 1
curl.exe -sSfL --retry 3 -o "$Work\site.msi" "$site/v$Expected/$($github.Name)"; if ($LASTEXITCODE -ne 0) { throw 'haji.men から取れません' }
$a = (Get-FileHash $github.FullName).Hash.ToLower(); $b = (Get-FileHash "$Work\site.msi").Hash.ToLower()
Write-Host "GitHub   $a $($github.Length)`nhaji.men $b $((Get-Item "$Work\site.msi").Length)"
Check ($a -eq $b -and $a -eq $sum) 'GitHub・haji.men・latest.json の SHA-256 が同じ'
$list = (Invoke-WebRequest "$site/v$Expected/SHA256SUMS.txt" -UseBasicParsing).Content; if ($list -is [byte[]]) { $list = [Text.Encoding]::UTF8.GetString($list) }
Check ($list -match "$sum\s+\*?$([regex]::Escape($github.Name))") 'SHA256SUMS.txt にも同じ値がある'
$head = curl.exe -sSI "$site/windows"
Write-Host "    /download/windows: $(($head | Where-Object { $_ -match '^(HTTP|location)' }) -join ' ')"
Check ("$head" -match [regex]::Escape("v$Expected/$($github.Name)")) 'ダウンロードのボタンの行き先が新しい版'
Write-Host "署名: $((Get-AuthenticodeSignature $github.FullName).Status)"

# 前の版を入れる
gh release download $From -p '*.msi' -D "$Work\base"; if ($LASTEXITCODE -ne 0) { throw '前の版を取れません' }
$base = (Get-ChildItem "$Work\base" -Filter *.msi | Select-Object -First 1).FullName
$process = Start-Process msiexec.exe -ArgumentList '/i', "`"$base`"", '/qn', '/norestart' -PassThru -Wait
if ($process.ExitCode -notin 0, 3010) { throw "前の版が入りません ($($process.ExitCode))" }
@"
`$list = New-WinUserLanguageList ja-JP
`$list[0].InputMethodTips.Add('0411:{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}{240DDA33-3137-46F6-86E5-B7EB79B110F4}')
Set-WinUserLanguageList `$list -Force
"@ | Set-Content "$Work\language.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Work\language.ps1" | Out-Host
Start-Sleep 20
if (-not (Wait-Typing)) { throw '前の版で打てません' }
$old = Get-Installed; Write-Host "入れた版: $($old.DisplayName) $($old.DisplayVersion)，エンジン $(Get-Engine)"

# 打てることを確かめてから，常駐の画面を手前から外す(先に外すと，試験のアプリが手前に出られない)
Write-Host "常駐の画面を最小にした: $([Dialogs]::Minimize('hosted-compute-agent'))，手前: $([Dialogs]::Front())"
# 入力メニューの「更新を確認」と同じ引数で開く
$updates = Join-Path $env:LOCALAPPDATA 'haji.men\IME\updates'
$app = Start-Process "$install\hajime-settings.exe" -ArgumentList '--check-for-updates' -PassThru
$screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
Write-Host "画面の使える範囲 $($screen.Width) x $($screen.Height)"
$clock = [Diagnostics.Stopwatch]::StartNew(); $offered = $false; $started = $false; $fetched = $null; $gone = 0; $seen = @{}; $gui = $false; $failure = $null
while ($clock.Elapsed.TotalMinutes -lt 25 -and -not $failure) {
    Start-Sleep -Milliseconds 500
    $file = Get-ChildItem $updates -Filter *.msi -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($file -and -not $fetched) {
        $fetched = (Get-FileHash $file.FullName).Hash.ToLower()
        Write-Host "    落とし終えた $([int]$clock.Elapsed.TotalSeconds) 秒: $($file.Name) $fetched"
    }
    foreach ($dialog in [Dialogs]::Find()) {
        $owner = (Get-Process -Id $dialog.Process -ErrorAction SilentlyContinue).ProcessName
        if ($owner -notin 'hajime-settings', 'msiexec') { continue }
        $key = "$($dialog.Window) $($dialog.Buttons)"
        if ($seen[$key]) { continue }; $seen[$key] = $true
        Write-Host "    窓 $([int]$clock.Elapsed.TotalSeconds) 秒 $owner [$($dialog.Title)] 位置 $($dialog.Rect) ボタン $($dialog.Buttons)`n      $($dialog.Text.Substring(0, [Math]::Min(1500, $dialog.Text.Length)))"
        Save-Screen "window-$($seen.Count)"
        if ($owner -eq 'hajime-settings') {
            if (-not $offered -and $dialog.Text -match "v$([regex]::Escape($Expected)) が利用可能です" -and $dialog.Text -match '更新しますか') { $offered = $true; Start-Sleep 1; $null = [Dialogs]::Press($dialog.Window, 6)
                # 更新のあいだ，手前の黒い画面(端末のアプリ)が止まらないかを見る．0.5 秒ごとに時刻を画面とファイルに書かせる
                "`$host.UI.RawUI.WindowTitle = 'hajime-victim'; while (`$true) { `$t = Get-Date -Format o; Write-Host `$t; Add-Content '$Work\victim.log' `$t; Start-Sleep -Milliseconds 500 }" | Set-Content "$Work\victim.ps1"
                $victim = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$Work\victim.ps1" -PassThru
                Start-Sleep 3; $raised = [Dialogs]::Raise('hajime-victim'); Write-Host "    手前の黒い画面を開いた($raised)，手前: $([Dialogs]::Front())" }
            else { $failure = $dialog.Text; $null = [Dialogs]::Press($dialog.Window, 7); $null = [Dialogs]::Press($dialog.Window, 2) }
        } elseif ($dialog.Buttons -match '(^| )7:') {
            # 再起動の問い．試験の機械は再起動できないので「いいえ」
            # 問いが出たまま 40 秒置いて様子を残し，それから押す(押したあとに機械が止まるなら，押したことが原因と分かる)
            Write-Host '    再起動の問いが出た．40 秒待つ'; Save-Screen 'restart-question'
            $Work | Out-Null; Set-Content "$Work\question.log" "$(Get-Date -Format HH:mm:ss) [$($dialog.Title)] $($dialog.Text) / $($dialog.Buttons)"
            Start-Sleep 40
            Add-Content "$Work\question.log" "$(Get-Date -Format HH:mm:ss) いいえを押す"; Write-Host '    「いいえ」を押す'
            Start-Sleep 12
            $null = [Dialogs]::Press($dialog.Window, 7); Add-Content "$Work\question.log" "$(Get-Date -Format HH:mm:ss) 押した"
        }
    }
    $running = @(Get-CimInstance Win32_Process -Filter "Name='msiexec.exe'" | Where-Object { $_.CommandLine -match '/passive' })
    if ($running) { if (-not $started) { $started = $true; Write-Host "    インストーラーが始まった $([int]$clock.Elapsed.TotalSeconds) 秒: $($running[0].CommandLine)" }; $gone = 0 }
    elseif ($started -and ++$gone -ge 6) { $gui = $true; break }
}
if ($victim) {
    Write-Host "    手前: $([Dialogs]::Front())，黒い画面のプロセス: $(if ($victim.HasExited) { "終わった($($victim.ExitCode))" } else { '動いている' })"
    $times = @(Get-Content "$Work\victim.log" -ErrorAction SilentlyContinue | ForEach-Object { [DateTimeOffset]::Parse($_) })
    $worst = 0; $where = ''
    for ($i = 1; $i -lt $times.Count; $i++) { $gap = ($times[$i] - $times[$i - 1]).TotalSeconds; if ($gap -gt $worst) { $worst = $gap; $where = $times[$i - 1].ToString('HH:mm:ss') } }
    $tail = ((Get-Date) - $times[-1].LocalDateTime).TotalSeconds
    Write-Host "    黒い画面の記録 $($times.Count) 回，いちばん長い間 $([Math]::Round($worst, 1)) 秒($where)，最後の記録から $([Math]::Round($tail, 1)) 秒"
    Check ($worst -lt 5 -and $tail -lt 5) '更新のあいだ，手前の端末のアプリが止まらない'
    Save-Screen 'victim'
}
Check $offered "「更新を確認」で $Expected が見つかった"
Check ($fetched -eq $sum) '画面から落とした MSI が，公開のものと同じ'
Check $gui "画面からインストーラーが動いて終わった($([int]$clock.Elapsed.TotalSeconds) 秒)"
if ($failure) { Write-Host "    失敗の知らせ: $failure" }
Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; StartTime = (Get-Date).AddMinutes(-30) } -ErrorAction SilentlyContinue | Where-Object { $_.Id -in 1033, 1034, 1038, 11707, 11708 } | Sort-Object TimeCreated | ForEach-Object { Write-Host "    $($_.TimeCreated.ToString('HH:mm:ss')) $($_.Id) $(($_.Message -split "`n")[0])" }
$now = @(Get-Installed)
Check ($now.Count -eq 1 -and $now[0].DisplayVersion -eq $Expected) "画面からの更新で $Expected になった(入っている版: $($now.DisplayVersion -join ' '))"
if ($now.DisplayVersion -notcontains $Expected) {
    Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$($github.FullName)`"", '/qn', '/norestart', '/l*v', "`"$Work\update.log`"" -PassThru -Wait
    Check ($process.ExitCode -in 0, 3010) "公開された MSI を直接入れた ($($process.ExitCode))"
}
Start-Sleep 5
Write-Host "    エンジン: $(Get-Engine)"
if (Test-Path "$install\app") { Check ((Get-Engine) -eq "$install\app\$Expected\hajime-engine.exe") '新しい版のエンジンだけが動いている' }
Check (Wait-Typing) '上書きのあと，新しく開いたアプリで日本語が打てる'
Save-Screen 'after-update'

$process = Start-Process msiexec.exe -ArgumentList '/x', @(Get-Installed)[0].PSChildName, '/qn', '/norestart', '/l*v', "`"$Work\uninstall.log`"" -PassThru -Wait
Check ($process.ExitCode -in 0, 3010) "削除した ($($process.ExitCode))"
Check (-not (Get-Engine)) '削除のあと，エンジンは止まっている'
Check (@(Get-Installed).Count -eq 0) '削除のあと，アプリの一覧に残っていない'
$pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations)
$left = @(Get-ChildItem $install -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$install\tsf\.old\*" })
$later = @($left | Where-Object { $file = $_.FullName; $pending | Where-Object { "$_".EndsWith($file.Substring(2), [StringComparison]::OrdinalIgnoreCase) } })
if ($later) { Write-Host "    再起動で消える: $($later.FullName -join ', ')" }
$left = @($left | Where-Object { $_ -notin $later })
Check ($left.Count -eq 0) "ファイルは残っていない ($($left.FullName -join ', '))"
if ($bad) { throw "だめ $($bad.Count) 件: $($bad -join '，')" }
Write-Host 'ok: 公開の確かめを終えました'
