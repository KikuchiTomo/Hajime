# 本物のインストーラーで，打ちながら上書きする(確認用の環境に実際に入れて消す)．
#   - 上書きのあいだ，漢字にならなかった時間と，エンジンがいなかった時間
#   - 上書きのあとに，学習が残っているか．--stop-running の終わりの値
#   - DLL の登録のあと・エンジンの切り替えのあと・古い版を消したあとで失敗したとき，前の版のまま打てるか
#   - 前の版の DLL が無くなった PC(-Broken)でも，上書きで打てるようになり，新しい版の DLL が無くなっても削除できるか
#   - ふつうに打って確定できるか(-Typing．check_wpf_clear.ps1)
param([Parameter(Mandatory = $true)][string]$Base, [Parameter(Mandatory = $true)][string]$Next, [int]$Count = 25, [Parameter(Mandatory = $true)][string]$Work)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
New-Item -ItemType Directory -Force $Work | Out-Null
$install = Join-Path $env:ProgramFiles 'Hajime'
$program = Join-Path $Work 'wpf_clear.exe'
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll (Join-Path $PSScriptRoot 'wpf_clear.cs') | Out-Host
if ($LASTEXITCODE -ne 0) { throw '試験のアプリを作れませんでした' }
$engines = 'hajime-engine', 'hajime-engine-host'
$bad = @()
function Check([bool]$Condition, [string]$Message) { if ($Condition) { Write-Host "ok: $Message" } else { Write-Host "だめ: $Message"; $script:bad += $Message } }
function Invoke-App([string[]]$Arguments) {
    $steps = @{}
    foreach ($line in @(& $program @Arguments)) { $parts = $line -split "`t", 2; $steps[$parts[0]] = $parts[1]; Write-Host "    $line" }
    $steps
}
function Get-Engine { @(Get-Process -Name $engines -ErrorAction SilentlyContinue | ForEach-Object { $_.Path }) -join ',' }
function Get-State {
    $class = 'CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}\InprocServer32'
    [pscustomobject]@{
        Engine = Get-Engine
        Dll64 = (Get-Item "HKLM:\Software\Classes\$class" -ErrorAction SilentlyContinue).GetValue('')
        Dll32 = (Get-Item "HKLM:\Software\Classes\WOW6432Node\$class" -ErrorAction SilentlyContinue).GetValue('')
        Run = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').Hajime
    }
}
# インストーラーの中の表を書き換える(msi.dll を直接呼ぶ)
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class MsiEdit {
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiOpenDatabaseW(string path, IntPtr mode, out uint database);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiDatabaseOpenViewW(uint database, string query, out uint view);
    [DllImport("msi.dll")] static extern uint MsiViewExecute(uint view, uint record);
    [DllImport("msi.dll")] static extern uint MsiViewFetch(uint view, out uint record);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiRecordGetStringW(uint record, uint field, StringBuilder value, ref uint length);
    [DllImport("msi.dll")] static extern int MsiRecordGetInteger(uint record, uint field);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiGetSummaryInformationW(uint database, string path, uint updates, out uint summary);
    [DllImport("msi.dll", CharSet = CharSet.Unicode)] static extern uint MsiSummaryInfoSetPropertyW(uint summary, uint property, uint type, int number, IntPtr time, string value);
    [DllImport("msi.dll")] static extern uint MsiSummaryInfoPersist(uint summary);
    [DllImport("msi.dll")] static extern uint MsiDatabaseCommit(uint database);
    [DllImport("msi.dll")] static extern uint MsiCloseHandle(uint handle);
    static void Check(uint code, string what) { if (code != 0) throw new Exception(what + " が失敗しました: " + code); }
    static void Run(uint database, string query) {
        uint view; Check(MsiDatabaseOpenViewW(database, query, out view), query);
        Check(MsiViewExecute(view, 0), query); MsiCloseHandle(view);
    }
    // after のすぐ後ろに，必ず失敗する処理を足す．cmd を使うと，試験そのものがコンソールの窓を出し，前に出る窓を変えてしまうので，窓を出さないものにする
    public static int AddFailure(string path, string after, int type) {
        uint database; Check(MsiOpenDatabaseW(path, (IntPtr)1, out database), "開く");
        var rows = new Dictionary<string, int>();
        uint view; Check(MsiDatabaseOpenViewW(database, "SELECT `Action`, `Sequence` FROM `InstallExecuteSequence`", out view), "読む"); Check(MsiViewExecute(view, 0), "読む");
        uint record;
        while (MsiViewFetch(view, out record) == 0) {
            var name = new StringBuilder(256); uint length = 256; Check(MsiRecordGetStringW(record, 1, name, ref length), "名前");
            rows[name.ToString()] = MsiRecordGetInteger(record, 2); MsiCloseHandle(record);
        }
        MsiCloseHandle(view);
        int number = rows[after];
        foreach (var row in rows) if (row.Value > number) Run(database, "UPDATE `InstallExecuteSequence` SET `Sequence` = " + (row.Value + 1) + " WHERE `Action` = '" + row.Key + "'");
        Run(database, "INSERT INTO `CustomAction` (`Action`, `Type`, `Source`, `Target`) VALUES ('CheckFail', " + type + ", 'INSTALLFOLDER', '\"[System64Folder]regsvr32.exe\" /s \"[INSTALLFOLDER]no-such-file.dll\"')");
        Run(database, "INSERT INTO `InstallExecuteSequence` (`Action`, `Condition`, `Sequence`) VALUES ('CheckFail', 'NOT REMOVE', " + (number + 1) + ")");
        // 中身の違うものと分かるよう，パッケージの番号を変える
        uint summary; Check(MsiGetSummaryInformationW(database, null, 1, out summary), "番号");
        Check(MsiSummaryInfoSetPropertyW(summary, 9, 30, 0, IntPtr.Zero, Guid.NewGuid().ToString("B").ToUpperInvariant()), "番号");
        Check(MsiSummaryInfoPersist(summary), "番号"); MsiCloseHandle(summary);
        Check(MsiDatabaseCommit(database), "書く"); MsiCloseHandle(database);
        return number + 1;
    }
}
'@
# 本物のインストーラーの写しに，決まった場所で必ず失敗する処理を足す
function New-FailingMsi([string]$Msi, [string]$Place) {
    $after, $type = @{ Registered = @('Register32', 3106); Switched = @('SwitchStart', 34); Removed = @('Reregister32', 3106) }[$Place]
    $copy = [string](Join-Path $Work "fail-$Place.msi")
    Copy-Item $Msi $copy -Force; (Get-Item $copy).IsReadOnly = $false
    Write-Host "$Place で失敗する版を作った($after のすぐ後ろ，$([MsiEdit]::AddFailure($copy, $after, $type)) 番)"
    $copy
}
# 辞書のファイルと大きさ．古い形(フォルダーの中の .louds など)と新しい形(dictionary.pack)を分けて数える
function Show-Dictionary([string]$When) {
    $size = { param($files) [Math]::Round((@($files) | Measure-Object Length -Sum).Sum / 1MB, 1) }
    $all = @(Get-ChildItem $install -Recurse -File -Force -ErrorAction SilentlyContinue)
    Write-Host "大きさ ${When}: 全体 $($all.Count) 個 $(& $size $all) MB"
    $folders = @(Get-ChildItem $install, "$install\data" -Directory -ErrorAction SilentlyContinue | Where-Object Name -match '^Dictionary')
    foreach ($folder in $folders) {
        $files = @(Get-ChildItem $folder.FullName -Recurse -File -Force)
        Write-Host "    辞書 $($folder.FullName): $($files.Count) 個 $(& $size $files) MB，dictionary.pack $(@($files | Where-Object Name -eq 'dictionary.pack').Count) 個，古い形 $(@($files | Where-Object Extension -match '^\.(louds|loudschars2|loudstxt3)$').Count) 個"
    }
    $folders
}
function Wait-Typing([string]$When) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    foreach ($attempt in 1..20) {
        if ((Invoke-App 'kana')['確定した'] -match '今日') { Write-Host "$When，打てるまで $([int]$clock.Elapsed.TotalSeconds) 秒($attempt 回目)"; return $true }
        Start-Sleep 5
    }
    $false
}
function Invoke-Typing([string]$Msi, [string]$Name) {
    $stop = Join-Path $Work "$Name.stop"; $output = Join-Path $Work "$Name.typing.txt"; $log = Join-Path $Work "$Name.log"
    # 自分のコンソールの窓を持たせない(前に出ている窓が閉じたとき，そこへ移ってしまい，本当のアプリと違う動きになる)
    $app = Start-Process $program -ArgumentList 'stream', "`"$stop`"" -RedirectStandardOutput $output -NoNewWindow -PassThru
    Start-Sleep 15
    $begin = Get-Date
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Msi`"", '/qn', '/norestart', '/l*v', "`"$log`"" -PassThru
    $null = $process.Handle
    $clock = [Diagnostics.Stopwatch]::StartNew(); $last = 0; $gap = 0; $done = $null
    while ($null -eq $done -or $clock.ElapsedMilliseconds - $done -lt 30000) {
        $now = $clock.ElapsedMilliseconds
        if (Get-Process -Name $engines -ErrorAction SilentlyContinue) { $last = $now }
        $gap = [Math]::Max($gap, $now - $last)
        if ($null -eq $done -and $process.HasExited) { $done = $now }
        Start-Sleep -Milliseconds 100
    }
    Set-Content $stop 1
    if (-not $app.WaitForExit(20000)) { Stop-Process $app -Force; $script:bad += "$Name 打つアプリが終わらない" }
    $rows = @(Get-Content $output -Encoding utf8 | Where-Object { $_ -like "打`t*" } | ForEach-Object { $f = $_ -split "`t"; [pscustomobject]@{ At = [datetime]::ParseExact($f[1], 'HH:mm:ss.fff', $null); Text = $f[2]; Window = $f[3] } })
    $good = $null; $worst = 0; $where = ''
    foreach ($row in $rows) { if ($row.Text -match '今日') { if ($good) { $span = ($row.At - $good).TotalMilliseconds; if ($span -gt $worst) { $worst = $span; $where = $good.ToString('HH:mm:ss.fff') } }; $good = $row.At } }
    # 最後まで漢字に戻らなかったときも数える
    if ($good -and $rows) { $span = ($rows[-1].At - $good).TotalMilliseconds; if ($span -gt $worst) { $worst = $span; $where = $good.ToString('HH:mm:ss.fff') } }
    $script:tail = if ($rows) { $rows[-1].Text } else { '' }
    Write-Host "結果 ${Name}: 終了コード $($process.ExitCode)，かかった時間 $([int]($done / 1000)) 秒(始め $($begin.ToString('HH:mm:ss')))，エンジンがいなかった最長 $gap ミリ秒，漢字と漢字のあいだの最長 $([int]$worst) ミリ秒($where から．ふだんは約 1000)"
    $rows | Group-Object { if ($_.Text -match '今日') { '漢字' } else { "ほか [$($_.Text)] $($_.Window)" } } | ForEach-Object { Write-Host "    $($_.Name): $($_.Count) 回" }
    Get-Content $log | Where-Object { $_ -match 'SwitchSave|SwitchStop|SwitchStart|RetireOldVersions|RestoreOldVersions|RollbackStart|RollbackStop|RollbackRegister|held in use|使用中' -and $_ -notmatch 'PROPERTY CHANGE|Property\(|condition' } | Select-Object -First 45 | ForEach-Object { $line = $_.Trim(); Write-Host "    log: $($line.Substring(0, [Math]::Min(230, $line.Length)))" }
    $process.ExitCode
}


# 起きたプロセスと終わったプロセスを，終わりの値と一緒に覚える
$events = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
$names = "ProcessName='hajime-engine.exe' OR ProcessName='hajime-engine-host.exe' OR ProcessName='taskkill.exe'"
$null = Register-CimIndicationEvent -Query "SELECT * FROM Win32_ProcessStartTrace WHERE $names" -SourceIdentifier started
$null = Register-CimIndicationEvent -Query "SELECT * FROM Win32_ProcessStopTrace WHERE ProcessName LIKE 'hajime-engin%' OR ProcessName LIKE 'taskkill%'" -SourceIdentifier stopped
function Show-Events([datetime]$Since) {
    Start-Sleep -Milliseconds 700
    Get-Event | Where-Object { $_.SourceIdentifier -in 'started', 'stopped' } | ForEach-Object {
        $new = $_.SourceEventArgs.NewEvent
        $at = [datetime]::FromFileTime([long]$new.TIME_CREATED)
        if ($at -ge $Since) { [pscustomobject]@{ At = $at; Text = "$($at.ToString('HH:mm:ss.fff')) $($new.ProcessName) $($new.ProcessID) $(if ($_.SourceIdentifier -eq 'started') { '始まり' } else { "終わり 値 $($new.ExitStatus)" })" } }
    } | Sort-Object At | ForEach-Object { Write-Host "        $($_.Text)" }
    Get-Event | Remove-Event -ErrorAction SilentlyContinue
}
function Get-Pipes { @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'hajime|haji' } | ForEach-Object { $_ -replace '^\\\\\.\\pipe\\', '' }) }
function Stop-Engine { Get-Process -Name ($engines + 'hajime-candidate-ui' + 'hajime-candidates') -ErrorAction SilentlyContinue | Stop-Process -Force }

$failing = New-FailingMsi $Next 'Switched'
$process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Base`"", '/qn', '/norestart' -PassThru -Wait
if ($process.ExitCode -notin 0, 3010) { throw "前の版が入りません ($($process.ExitCode))" }
@"
`$list = New-WinUserLanguageList ja-JP
`$list[0].InputMethodTips.Add('0411:{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}{240DDA33-3137-46F6-86E5-B7EB79B110F4}')
Set-WinUserLanguageList `$list -Force
"@ | Set-Content "$Work\language.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Work\language.ps1" | Out-Host
Start-Sleep 20
if (-not (Wait-Typing '前の版を入れて')) { throw '前の版で打てません' }
$before = Get-Engine
Write-Host "前の版のエンジン: $before"
Write-Host "パイプ: $(Get-Pipes)"

# (2) 切り替えたすぐあとの失敗を，打ちながらくり返す
$lost = 0
foreach ($attempt in 1..$Count) {
    $stop = Join-Path $Work "loop-$attempt.stop"; $output = Join-Path $Work "loop-$attempt.typing.txt"
    if (-not (Get-Engine)) { Start-Process $before; Start-Sleep 4 }
    $app = Start-Process $program -ArgumentList 'stream', "`"$stop`"" -RedirectStandardOutput $output -NoNewWindow -PassThru
    Start-Sleep 8
    Get-Event | Remove-Event -ErrorAction SilentlyContinue
    $since = Get-Date
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$failing`"", '/qn', '/norestart', '/l*v', "`"$Work\loop-$attempt.log`"" -PassThru
    $null = $process.Handle
    # プロセスの出入りとパイプの有無を，変わったときだけ書く
    $trail = @(); $last = ''; $ended = $null; $held = @{}
    while ($null -eq $ended -or ((Get-Date) - $ended).TotalSeconds -lt 5) {
        $list = @(Get-Process -Name 'hajime-engine', 'hajime-engine-host', 'hajime-candidates', 'hajime-candidate-ui' -ErrorAction SilentlyContinue)
        foreach ($item in $list) { if (-not $held.ContainsKey($item.Id)) { try { $null = $item.Handle; $held[$item.Id] = $item } catch { } } }
        $state = (@($list | Sort-Object Id | ForEach-Object { "$($_.Name)#$($_.Id)" }) + @(Get-Pipes | ForEach-Object { $_.Split('.')[-1] + '口' })) -join ' '
        if ($state -ne $last) { $trail += "$((Get-Date).ToString('HH:mm:ss.fff')) $state"; $last = $state }
        if ($null -eq $ended -and $process.HasExited) { $ended = Get-Date }
        Start-Sleep -Milliseconds 15
    }
    $now = Get-Engine
    Set-Content $stop 1; if (-not $app.WaitForExit(20000)) { Stop-Process $app -Force }
    $good = $now -eq $before
    Write-Host "$(if ($good) { 'ok' } else { 'だめ' }): $attempt 回目 終了コード $($process.ExitCode)，5 秒後のエンジン [$now]，パイプ [$(Get-Pipes)]"
    if (-not $good -or $attempt -le 2) {
        $trail | ForEach-Object { Write-Host "      $_" }
        $held.Values | ForEach-Object { if ($_.HasExited) { Write-Host "      終わりの値 $($_.Name)#$($_.Id): $($_.ExitCode) $($_.ExitTime.ToString('HH:mm:ss.fff'))" } }
        Show-Events $since
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $since; Level = 2 } -ErrorAction SilentlyContinue | Where-Object Message -match 'hajime' | Select-Object -First 3 | ForEach-Object { Write-Host "      イベント $($_.TimeCreated.ToString('HH:mm:ss.fff')) $($_.ProviderName): $(($_.Message -split "`n")[0..3] -join ' ')" }
    } else { Get-Event | Remove-Event -ErrorAction SilentlyContinue }
    if (-not $good) {
        $lost++
        Start-Sleep 20
        Write-Host "    さらに 20 秒後のエンジン [$(Get-Engine)]"
        # サインインし直したときと同じく，登録の値を始める
        $run = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run').Hajime
        Start-Process cmd.exe -ArgumentList '/c', "start `"`" $run" -WindowStyle Hidden; Start-Sleep 4
        Write-Host "    登録の値を始めたあとのエンジン [$(Get-Engine)]，打てるか $((Invoke-App 'kana')['確定した'])"
    }
}
Write-Host "結果 loop: $Count 回のうち，前の版のエンジンに戻らなかった $lost"
