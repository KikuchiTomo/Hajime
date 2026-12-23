# 確認用: check_public.ps1 を動かし，出力を 1 行ずつ時刻を付けてファイルに残す(機械が落ちても，落ちる前まで読めるように)
$work = "$env:RUNNER_TEMP\work"
$log = "$work\out.log"
"$(Get-Date -Format HH:mm:ss) 始め" | Add-Content -Encoding utf8 $log
try {
    & "$PSScriptRoot\check_public.ps1" -From $env:FROM -Expected $env:NEXT -Work $work *>&1 | ForEach-Object { "$(Get-Date -Format HH:mm:ss) $_" | Add-Content -Encoding utf8 $log }
} catch { "$(Get-Date -Format HH:mm:ss) 例外 $_" | Add-Content -Encoding utf8 $log }
'おわり' | Set-Content -Encoding utf8 "$work\done.log"
