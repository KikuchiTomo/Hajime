# 確認用: 2 秒おきに，機械の様子(動いているプロセスの増減・Windows の記録・インストーラーの記録の終わり)をファイルに残す
$work = "$env:RUNNER_TEMP\work"
$before = @{}; Get-Process | ForEach-Object { $before[$_.Id] = $_.ProcessName }
$last = (Get-Date).AddSeconds(-5)
while ($true) {
    $now = Get-Date; $stamp = $now.ToString('HH:mm:ss')
    $current = @{}; Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $current[$_.Id] = $_.ProcessName }
    $gone = @($before.Keys | Where-Object { -not $current.ContainsKey($_) } | ForEach-Object { $before[$_] })
    $came = @($current.Keys | Where-Object { -not $before.ContainsKey($_) } | ForEach-Object { $current[$_] })
    if ($gone -or $came) { "$stamp 消えた: $($gone -join ' ') / 増えた: $($came -join ' ')" | Add-Content -Encoding utf8 "$work\process.log" }
    $before = $current
    foreach ($log in 'System', 'Application') {
        Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $last } -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 16384 } |
            ForEach-Object { "$($_.TimeCreated.ToString('HH:mm:ss')) $log $($_.ProviderName) $($_.Id) $(("$($_.Message)" -replace '\s+', ' ').Substring(0, [Math]::Min(260, ("$($_.Message)" -replace '\s+', ' ').Length)))" } | Add-Content -Encoding utf8 "$work\events.log"
    }
    $last = $now
    $msi = Get-ChildItem $env:TEMP, "$env:SystemRoot\Temp" -Filter 'MSI*.LOG' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($msi) { "$stamp $($msi.FullName) $($msi.Length)" | Set-Content -Encoding utf8 "$work\msi-tail.log"; Get-Content $msi.FullName -Tail 160 -ErrorAction SilentlyContinue | Add-Content -Encoding utf8 "$work\msi-tail.log" }
    Start-Sleep 2
}
