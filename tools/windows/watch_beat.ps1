# 1 秒ごとに，生きていることと，再起動の記録(System の 1074 など)を，この枝のコミットの状態欄へ送る(確認用の機械は，消えると手元の記録も失うため)
param([Parameter(Mandatory = $true)][string]$Work)
$url = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"; $since = Get-Date; $seen = @{}; $count = 0
function Send([string]$Context, [string]$Text) {
    $line = "$(Get-Date -Format HH:mm:ss) $($Text -replace '\s+', ' ')"; if ($line.Length -gt 138) { $line = $line.Substring(0, 138) }
    Add-Content "$Work\beat.log" "$Context $line"
    $body = @{ state = 'pending'; context = $Context; description = $line } | ConvertTo-Json -Compress
    try { $null = Invoke-RestMethod -Method Post -Uri $url -Headers @{ Authorization = "Bearer $env:GH_TOKEN"; Accept = 'application/vnd.github+json' } -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -TimeoutSec 5 }
    catch { Add-Content "$Work\beat.log" "送れない $($_.Exception.Message)" }
}
Send 'heartbeat' 'start'
while ($true) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 1073, 109, 13; StartTime = $since } -ErrorAction SilentlyContinue)) {
        if (-not $seen["$($e.RecordId)"]) { $seen["$($e.RecordId)"] = $true; $i = 0; foreach ($part in [regex]::Matches(($e.Message -replace '\s+', ' '), '.{1,110}')) { Send "restart-event-$($e.Id)-$i" $part.Value; $i++; if ($i -ge 4) { break } } } }
    foreach ($line in @(Get-Content "$Work\restart.log" -ErrorAction SilentlyContinue | Select-Object -Skip 1)) { if (-not $seen[$line]) { $seen[$line] = $true; Send 'restart-signal' $line } }
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; Id = 1033, 1038, 1042; StartTime = $since } -ErrorAction SilentlyContinue)) {
        if (-not $seen["a$($e.RecordId)"]) { $seen["a$($e.RecordId)"] = $true; Send "installer-$($e.Id)" $e.Message } }
    # インストーラーが始まるまでは 20 秒に 1 回だけ送る(送る回数の上限のため)
    $busy = @(Get-Process msiexec -ErrorAction SilentlyContinue).Count
    if ($count++ % $(if ($busy -gt 1) { 3 } else { 20 }) -eq 0) { Send 'heartbeat' "msiexec $busy" }
    Start-Sleep 1
}
