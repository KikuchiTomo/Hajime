# 裏方(SYSTEM)として動き，再起動の記録・Windows Installer の終わりの記録・詳しい記録の最後の行を，この枝のコミットの状態欄へすぐ送る．
# 利用者の画面の側のプロセスは，再起動が始まると真っ先に終わらされるので，こちらで最後まで見届ける
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Url)
$token = (Get-Content "$Work\token.txt" -Raw).Trim(); $since = Get-Date; $seen = @{}; $size = -1; $beat = [Diagnostics.Stopwatch]::StartNew()
Add-Type -AssemblyName System.Net.Http
$client = [Net.Http.HttpClient]::new(); $client.Timeout = [TimeSpan]::FromSeconds(5)
$client.DefaultRequestHeaders.TryAddWithoutValidation('Authorization', "Bearer $token") | Out-Null; $client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', 'check') | Out-Null
$waiting = [Collections.Generic.List[object]]::new()
function Send([string]$Context, [string]$Text) {
    $line = "$(Get-Date -Format HH:mm:ss.f) $($Text -replace '\s+', ' ')"; if ($line.Length -gt 138) { $line = $line.Substring(0, 138) }
    Add-Content "$Work\system.log" "$Context $line"
    $body = @{ state = 'pending'; context = $Context; description = $line } | ConvertTo-Json -Compress
    # 返事を待たずに次へ進む
    $waiting.Add($client.PostAsync($Url, [Net.Http.StringContent]::new($body, [Text.Encoding]::UTF8, 'application/json')))
}
Send 'sys-start' "user $env:USERNAME"
while ($true) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 1073, 109, 13, 6006; StartTime = $since } -ErrorAction SilentlyContinue)) {
        if (-not $seen["$($e.RecordId)"]) { $seen["$($e.RecordId)"] = $true; $i = 0; foreach ($part in [regex]::Matches(($e.Message -replace '\s+', ' '), '.{1,115}')) { Send "sys-restart-$($e.Id)-$i" $part.Value; $i++; if ($i -ge 4) { break } } } }
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; StartTime = $since } -ErrorAction SilentlyContinue)) {
        if (-not $seen["a$($e.RecordId)"]) { $seen["a$($e.RecordId)"] = $true; if ($e.Message -match '0\.4\.19') { Send "sys-installer-$($e.Id)" $e.Message } } }
    foreach ($line in @(Get-Content "$Work\restart.log" -ErrorAction SilentlyContinue | Select-Object -Skip 1)) { if (-not $seen[$line]) { $seen[$line] = $true; Send 'sys-signal' $line } }
    # 更新のインストーラーの詳しい記録(利用者の一時フォルダ)の最後の行
    $log = Get-ChildItem 'C:\Users\runneradmin\AppData\Local\Temp\MSI*.LOG' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($log -and (Test-Path 'C:\Users\runneradmin\AppData\Local\haji.men\IME\updates\*.msi')) {
        try {
            $f = [IO.File]::Open($log.FullName, 'Open', 'Read', 'ReadWrite,Delete')
            if ($f.Length -ne $size -and ($beat.ElapsedMilliseconds -gt 1500 -or $size -gt 40MB)) {
                $size = $f.Length; $f.Seek([Math]::Max(0, $f.Length - 1200), 'Begin') | Out-Null; $r = [IO.StreamReader]::new($f, [Text.Encoding]::Unicode)
                $tail = @(($r.ReadToEnd() -split "`n") | Where-Object { $_.Trim() } | Select-Object -Last 1); Send 'sys-log' "$size $($tail[0])"; $beat.Restart()
            }
            $f.Dispose()
        } catch { }
    }
    if ($beat.ElapsedMilliseconds -gt 5000) { Send 'sys-beat' "alive $(@(Get-Process msiexec -ErrorAction SilentlyContinue).Count)"; $beat.Restart() }
    Start-Sleep -Milliseconds 300
}
