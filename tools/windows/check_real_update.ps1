# 本物のインストーラーで，打ちながら上書きする(確認用の環境に実際に入れて消す)．
#   - 上書きのあいだ，漢字にならなかった時間と，エンジンがいなかった時間
#   - 上書きのあとに，学習が残っているか．--stop-running の終わりの値
#   - 途中で失敗したとき(-Fail)，前の版のまま打てるか
param([Parameter(Mandatory = $true)][string]$Base, [Parameter(Mandatory = $true)][string]$Next, [string]$Fail, [switch]$Broken, [Parameter(Mandatory = $true)][string]$Work)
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
} elseif ($Fail) {
    $code = Invoke-Typing $Fail 'fail'
    Check ($tail -match '今日') "失敗のあと，同じアプリで打ち続けられた(最後に打ったもの: $tail)"
    Check ($code -eq 1603) "失敗するインストーラーは失敗した ($code)"
    $after = Get-State; $after | Format-List | Out-Host
    foreach ($name in 'Engine', 'Dll64', 'Dll32', 'Run') { Check ($after.$name -eq $before.$name) "失敗のあと，$name が前の版に戻った" }
    foreach ($path in $before.Dll64, $before.Dll32) { Check ($path -and (Test-Path $path)) "前の版の DLL がある ($path)" }
    Check (Wait-Typing '失敗のあと') '失敗のあと，新しく開いたアプリで打てる'
    Check ((Invoke-App 'first', 'kisha')['候補'] -in $seen, $word) '失敗のあとの 1 番目の候補が，上書きの前と同じか，学習したもの'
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
Check ($after.Engine -like "$install\app\*\hajime-engine.exe") "新しいエンジンだけが動いている"
foreach ($path in $after.Dll64, $after.Dll32) { Check ($path -and $path -ne $before.Dll64 -and $path -ne $before.Dll32 -and (Test-Path $path)) "新しい DLL が登録されている ($path)" }
Check (Wait-Typing '上書きのあと') '上書きのあと，新しく開いたアプリで打てる'
Check ((Invoke-App 'first', 'kisha')['候補'] -eq $word) '上書きのあとも学習が残っている'
foreach ($folder in 'app', 'tsf', 'data') { Write-Host "${folder}: $(@(Get-ChildItem "$install\$folder" -Force -ErrorAction SilentlyContinue).Name -join ' ')" }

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

$process = Start-Process msiexec.exe -ArgumentList '/x', "`"$Next`"", '/qn', '/norestart', '/l*v', "`"$Work\uninstall.log`"" -PassThru -Wait
Check ($process.ExitCode -in 0, 3010) "削除した ($($process.ExitCode))"
Check (-not (Get-Engine)) '削除のあと，エンジンは止まっている'
$left = @(Get-ChildItem $install -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object FullName -notlike "$install\tsf\.old\*")
Check ($left.Count -eq 0) "ファイルは残っていない ($($left.FullName -join ', '))"
if ($bad) { throw "だめ $($bad.Count) 件: $($bad -join '，')" }
Write-Host 'ok: 本物の上書きの確かめを終えました'
