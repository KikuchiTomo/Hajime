# 確認用: 打ったあと 2 分半置いても，エンジンが同じプロセスのまま残り，続けて打てるかを見る(2 つ目のモデルは 120 秒で手放される)
param([Parameter(Mandatory = $true)][string]$Work, [int]$Rounds = 2)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
New-Item -ItemType Directory -Force $Work | Out-Null
$program = Join-Path $Work 'wpf_clear.exe'
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll (Join-Path $PSScriptRoot 'wpf_clear.cs') | Out-Host
if ($LASTEXITCODE -ne 0) { throw '試験のアプリを作れません' }
function Get-Engine { Get-Process -Name hajime-engine, hajime-engine-host -ErrorAction SilentlyContinue | Select-Object -First 1 }
function Invoke-App([string]$Mode) {
    $steps = @{}
    foreach ($line in @(& $program $Mode)) { $parts = $line -split "`t", 2; $steps[$parts[0]] = $parts[1] }
    $steps['確定した']
}
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
$since = Get-Date; $bad = 0
foreach ($attempt in 1..4) { $text = Invoke-App 'kana'; if ($text -match '今日') { break } }
if ($text -notmatch '今日') { throw "IME が働いていません [$text]" }
foreach ($round in 1..$Rounds) {
    $texts = @(1..4 | ForEach-Object { Invoke-App 'normal' })
    $engine = Get-Engine; if (-not $engine) { throw '置く前にエンジンがいません' }
    $null = $engine.Handle; $id = $engine.Id
    $part = @($engine.Modules | Where-Object ModuleName -like 'ggml-cpu*').ModuleName -join ' '
    $before = [Math]::Round($engine.PrivateMemorySize64 / 1MB); $clock = [Diagnostics.Stopwatch]::StartNew(); $low = $before; $ended = $null
    while ($clock.Elapsed.TotalSeconds -lt 160) {
        Start-Sleep 1
        if ($engine.HasExited) { $ended = $clock.Elapsed.TotalSeconds; break }
        $engine.Refresh(); $low = [Math]::Min($low, [Math]::Round($engine.PrivateMemorySize64 / 1MB))
    }
    $now = Get-Engine
    $result = if ($null -eq $ended) { '残った' } else { "終わった($([int]$ended) 秒，値 0x$('{0:X8}' -f $engine.ExitCode))" }
    $after = if ($now) { Invoke-App 'normal' } else { '' }
    $good = $null -eq $ended -and $now -and $now.Id -eq $id -and (Get-Engine).Id -eq $id -and $after -match '今日'
    if (-not $good) { $bad++ }
    Write-Host "$(if ($good) { 'ok' } else { 'だめ' }): 置く $round 回目 CPU [$cpu] 計算の部品 [$part] エンジン $id $result，専用のメモリー $before MB → いちばん少ないとき $low MB，前の文 [$($texts -join ' / ')]，あとの文 [$after]"
}
Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'Application Error|Windows Error Reporting' -and $_.Message -match 'hajime' } | ForEach-Object { Write-Host "落ちた記録 $($_.TimeCreated) $($_.ProviderName): $(($_.Message -split "`n")[0..5] -join ' ')" }
Write-Host "結果 idle: $Rounds 回のうち，だめ $bad"
if ($bad) { throw '置いたあとにエンジンが残っていません' }
