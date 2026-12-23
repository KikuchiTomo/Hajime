# 確認用: TSF の DLL だけを 1 回ごとに入れ替え，stallenter を同じ台で交互に流して，余分な改行と失われた文字を数える
param([string]$Work, [string]$Before, [string]$After, [int]$Count)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Work | Out-Null
$program = "$Work\wpf_clear.exe"
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll "$PSScriptRoot\wpf_clear.cs" | Out-Host
if ($LASTEXITCODE -ne 0) { throw '組み立てられません' }
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$registered = (Get-ItemProperty 'HKLM:\SOFTWARE\Classes\CLSID\{EB1C48DA-A029-48BC-8F14-9AB36D3F1FBC}\InprocServer32').'(default)'
$source = @{ before = $Before; after = $After }
$hash = @{}
foreach ($name in 'before', 'after') { $hash[$name] = (Get-FileHash $source[$name]).Hash; Write-Host "$name $($hash[$name]) $($source[$name])" }
if ($hash.before -eq $hash.after) { throw '2 つの DLL が同じです' }
Write-Host "登録されている DLL: $registered $((Get-FileHash $registered).Hash)"

$script:serial = 0
function Set-Library([string]$Name) {
    # 読み込んでいるほかのアプリがあっても，名前は変えられる
    $script:serial++
    Rename-Item $registered "hajime_tsf.dll.$($script:serial).old"
    Copy-Item $source[$Name] $registered
}
function Invoke-Case([string]$Mode) {
    $steps = @{}
    foreach ($line in @(& $program $Mode)) { $parts = $line -split "`t", 2; $steps[$parts[0]] = $parts[1] }
    $steps
}
foreach ($name in 'before', 'after') {
    Set-Library $name
    $text = ''
    foreach ($attempt in 1..4) { $text = (Invoke-Case 'kana')['確定した']; if ($text -match '今日') { break } }
    if ($text -notmatch '今日') { throw "$name で IME が働いていません [$text]" }
}

$rows = foreach ($round in 1..$Count) {
    # 順番のかたよりが出ないよう，組ごとに先後を入れ替える
    $order = if ($round % 2) { 'before', 'after' } else { 'after', 'before' }
    foreach ($name in $order) {
        Set-Library $name
        $steps = Invoke-Case 'stallenter'
        $typed = $steps['打った']; $final = $steps['確定した']
        $loaded = "$($steps['DLL'])".StartsWith($hash[$name])
        $valid = $steps.ContainsKey('終わり') -and $loaded -and $typed -match '今日'
        $row = [pscustomobject]@{
            Name = $name; Valid = $valid; Crashed = -not $steps.ContainsKey('終わり')
            Newline = "$final" -match '\\[rn]'
            Lost = ("$final" -replace '\\[rn]', '') -ne $steps['Space を押した']
            Gap = $steps['エンジンを落としてから Enter まで(ミリ秒)']
        }
        Write-Host "回 $round $name 数える=$valid DLL=$loaded 改行=$($row.Newline) 失われた=$($row.Lost) 間=$($row.Gap) 打った=[$typed] Space=[$($steps['Space を押した'])] 確定=[$final]"
        $row
    }
}
foreach ($name in 'before', 'after') {
    $all = @($rows | Where-Object Name -eq $name); $valid = @($all | Where-Object Valid)
    Write-Host "結果 ${name}: 数えた $($valid.Count) / $($all.Count)，落ちた $(@($all | Where-Object Crashed).Count)，余分な改行 $(@($valid | Where-Object Newline).Count)，文字が失われたか違う $(@($valid | Where-Object Lost).Count)"
}
