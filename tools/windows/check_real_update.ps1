# 本物のインストーラーで，打ちながら上書きする(確認用の環境に実際に入れて消す)．
#   - 上書きのあいだ，漢字にならなかった時間と，エンジンがいなかった時間
#   - 上書きのあとに，学習が残っているか．--stop-running の終わりの値
#   - DLL の登録のあと・エンジンの切り替えのあと・古い版を消したあとで失敗したとき，前の版のまま打てるか
#   - 前の版の DLL が無くなった PC(-Broken)でも，上書きで打てるようになり，新しい版の DLL が無くなっても削除できるか
#   - ふつうに打って確定できるか(-Typing．check_wpf_clear.ps1)
param([Parameter(Mandatory = $true)][string]$Base, [Parameter(Mandatory = $true)][string]$Next, [switch]$Broken, [switch]$Typing, [Parameter(Mandatory = $true)][string]$Work)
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

$failing = [ordered]@{}
if (-not $Broken) { foreach ($place in 'Registered', 'Switched', 'Removed') { $failing[$place] = New-FailingMsi $Next $place } }

# 前の版を入れて，打てるようにする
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
$before = Get-State; $before | Format-List | Out-Host

$null = Show-Dictionary '更新の前'
$learned = Invoke-App 'learn', 'kisha'
$word = $learned['選んだ候補']
Check ($word -and $word -ne $learned['1 回目の候補']) "学習させた($($learned['1 回目の候補']) → $word)"
$seen = (Invoke-App 'first', 'kisha')['候補']
Write-Host "上書きの前の 1 番目の候補: $seen"

if ($Broken) {
    # 前の版の DLL が無く，登録の先も無い DLL になった状態にする(前の版のインストーラーが途中で失敗した形)
    foreach ($path in $before.Dll64, $before.Dll32) {
        try { Remove-Item $path -Force } catch { Rename-Item $path "$([IO.Path]::GetFileName($path)).gone"; Write-Host "読み込まれていて消せないので名前を変えた: $path" }
    }
    $class = 'CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}\InprocServer32'
    Set-Item "HKLM:\Software\Classes\$class" "$install\tsf\0.9.99\hajime_tsf.dll"
    Set-Item "HKLM:\Software\Classes\WOW6432Node\$class" "$install\tsf\0.9.99\x86\hajime_tsf.dll"
    $text = (Invoke-App 'kana')['確定した']
    Write-Host "壊れた状態で，新しく開いたアプリに打った結果: [$text]"
    Check ($text -notmatch '今日') '壊れた状態では打てない(壊せている)'
} else {
    foreach ($place in 'Registered', 'Switched', 'Removed') {
        $code = Invoke-Typing $failing[$place] "fail-$place"
        Check ($tail -match '今日') "$place で失敗のあと，同じアプリで打ち続けられた(最後に打ったもの: $tail)"
        Check ($code -eq 1603) "$place で失敗した ($code)"
        $after = Get-State; $after | Format-List | Out-Host
        foreach ($name in 'Engine', 'Dll64', 'Dll32', 'Run') { Check ($after.$name -eq $before.$name) "$place で失敗のあと，$name が前の版に戻った" }
        foreach ($path in $before.Dll64, $before.Dll32) { Check ($path -and (Test-Path $path)) "前の版の DLL がある ($path)" }
        Check (Wait-Typing "$place で失敗のあと") "$place で失敗のあと，新しく開いたアプリで打てる"
        Check ((Invoke-App 'first', 'kisha')['候補'] -in $seen, $word) "$place で失敗のあとの 1 番目の候補が，上書きの前と同じか，学習したもの"
    }
}

if ($Broken) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process msiexec.exe -ArgumentList '/i', "`"$Next`"", '/qn', '/norestart', '/l*v', "`"$Work\update.log`"" -PassThru
    $null = $process.Handle
    if (-not $process.WaitForExit(900000)) {
        Get-CimInstance Win32_Process -Filter "Name='rundll32.exe' OR Name='regsvr32.exe' OR Name='msiexec.exe'" | ForEach-Object { Write-Host "    $($_.Name): $($_.CommandLine)" }
        throw 'だめ: 壊れた版からの上書きが終わらない'
    }
    $code = $process.ExitCode
    Write-Host "壊れた版からの上書き: $([int]$clock.Elapsed.TotalSeconds) 秒"
    Start-Sleep 5
} else { $code = Invoke-Typing $Next 'update' }
if (-not $Broken) { Check ($tail -match '今日') "上書きのあと，同じアプリで打ち続けられた(最後に打ったもの: $tail)" }
Check ($code -in 0, 3010) "上書きできた ($code)"
$after = Get-State; $after | Format-List | Out-Host
$versions = @(Get-ChildItem "$install\app" -Directory -ErrorAction SilentlyContinue)
Check ($versions.Count -eq 1 -and $after.Engine -eq "$($versions[0].FullName)\hajime-engine.exe" -and $after.Engine -ne $before.Engine) "新しいエンジンだけが動いていて，app には新しい版だけがある ($($versions.Name -join ' '))"
$dictionaries = @(Show-Dictionary '更新のあと')
$old = @($dictionaries | ForEach-Object { Get-ChildItem $_.FullName -Recurse -File -Force } | Where-Object Extension -match '^\.(louds|loudschars2|loudstxt3)$')
Check (-not (Test-Path "$install\Dictionary") -and $dictionaries.Count -eq 1 -and $old.Count -eq 0) "古い辞書は残っていない(辞書のフォルダー $($dictionaries.Count) つ，古い形のファイル $($old.Count) 個)"
Check ($dictionaries.Count -eq 1 -and (Get-ChildItem $dictionaries[0].FullName -Recurse -Filter dictionary.pack)) '新しい形の辞書がある'
foreach ($path in $after.Dll64, $after.Dll32) { Check ($path -and $path -ne $before.Dll64 -and $path -ne $before.Dll32 -and (Test-Path $path)) "新しい DLL が登録されている ($path)" }
Check (Wait-Typing '上書きのあと') '上書きのあと，新しく開いたアプリで打てる'
Check ((Invoke-App 'first', 'kisha')['候補'] -eq $word) '上書きのあとも学習が残っている'
foreach ($folder in 'app', 'tsf', 'data') { Write-Host "${folder}: $(@(Get-ChildItem "$install\$folder" -Force -ErrorAction SilentlyContinue).Name -join ' ')" }

if ($Typing) {
    $results = & (Join-Path $PSScriptRoot 'check_wpf_clear.ps1') -Work "$Work\typing" -Count 5
    foreach ($item in $results) { Check ($item.Crashed + $item.Returned + $item.Untested -eq 0) "打つ試験 $($item.Mode): 落ちた $($item.Crashed)，期待と違う $($item.Returned)，数えない $($item.Untested)" }
    Check (@($results).Count -eq 5) "打つ試験を 5 種類とも流した ($(@($results).Count))"
}

# 学習した直後に，頼んで終わらせる
$engine = $after.Engine
$learned = Invoke-App 'learn', 'kouen'
$clock = [Diagnostics.Stopwatch]::StartNew()
$stopped = Start-Process $engine -ArgumentList '--stop-running' -PassThru -Wait
Check ($stopped.ExitCode -eq 0) "--stop-running は 0 で終わった ($($stopped.ExitCode)，$($clock.ElapsedMilliseconds) ミリ秒)"
$again = Start-Process $engine -ArgumentList '--stop-running' -PassThru -Wait
Write-Host "続けて頼んだときの --stop-running: $($again.ExitCode)(動いていなければ 2．打つアプリが無いので起動し直されていないはず)"
if (-not (Get-Engine)) { Start-Process $engine }
$null = Wait-Typing '頼んで終わらせたあと'
Check ((Invoke-App 'first', 'kouen')['候補'] -eq $learned['選んだ候補']) "--stop-running の直前の学習が残っている ($($learned['1 回目の候補']) → $($learned['選んだ候補']))"

if ($Broken) {
    foreach ($path in $after.Dll64, $after.Dll32) { try { Remove-Item $path -Force } catch { Rename-Item $path "$([IO.Path]::GetFileName($path)).gone" } }
    Write-Host '新しい版の DLL を無くしてから削除する'
}
$process = Start-Process msiexec.exe -ArgumentList '/x', "`"$Next`"", '/qn', '/norestart', '/l*v', "`"$Work\uninstall.log`"" -PassThru
$null = $process.Handle
if (-not $process.WaitForExit(300000)) {
    Get-CimInstance Win32_Process -Filter "Name='rundll32.exe' OR Name='regsvr32.exe' OR Name='msiexec.exe'" | ForEach-Object { Write-Host "    $($_.Name): $($_.CommandLine)" }
    throw 'だめ: 削除が終わらない'
}
Check ($process.ExitCode -in 0, 3010) "削除した ($($process.ExitCode))"
Check (-not (Get-Engine)) '削除のあと，エンジンは止まっている'
$left = @(Get-ChildItem $install -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$install\tsf\.old\*" -and $_.Name -notlike '*.gone' })
# 読み込まれていて消せず，Windows Installer が再起動で消すよう登録したものは，分けて書く
$pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations)
$pending | Where-Object { $_ -like '*Hajime*' } | ForEach-Object { Write-Host "    再起動での処理の登録: $_" }
$later = @($left | Where-Object { $file = $_.FullName; $pending | Where-Object { "$_".EndsWith($file.Substring(2), [StringComparison]::OrdinalIgnoreCase) } })
if ($later) { Write-Host "再起動で消える: $($later.FullName -join ', ')" }
$left = @($left | Where-Object { $_ -notin $later })
Check ($left.Count -eq 0) "ファイルは残っていない ($($left.FullName -join ', '))"
if ($bad) { throw "だめ $($bad.Count) 件: $($bad -join '，')" }
Write-Host 'ok: 本物の上書きの確かめを終えました'
