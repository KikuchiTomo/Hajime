# WPF の TextBox で，組み立て中にアプリが欄を空にしても，アプリが落ちず，消えた文字が戻らないことを確かめる(wpf_clear.cs)．
# Hajime IME を入れて，エンジンが動いている環境で動かす．落ちた回と，文字が戻った回の数を返す
#
# 使い方: tools/windows/check_wpf_clear.ps1 -Work <作業フォルダ> [-Count 5]
param([Parameter(Mandatory = $true)][string]$Work, [int]$Count = 5)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$program = Join-Path $Work 'wpf_clear.exe'
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll (Join-Path $PSScriptRoot 'wpf_clear.cs') | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'wpf_clear.cs を組み立てられませんでした' }

[Console]::OutputEncoding = [Text.Encoding]::UTF8
function Invoke-Case([string]$Mode) {
    $lines = @(& $program $Mode)
    $code = $LASTEXITCODE
    Write-Host "--- $Mode 終了コード 0x$('{0:X8}' -f $code)"
    $lines | ForEach-Object { Write-Host "    $_" }
    $steps = @{}
    foreach ($line in $lines) { $parts = $line -split "`t", 2; $steps[$parts[0]] = $parts[1] }
    [pscustomobject]@{ Code = $code; Steps = $steps; Finished = $steps.ContainsKey('終わり') }
}

# IME が働いていなければ，落ちなくても確かめたことにならない
$sane = $null
foreach ($attempt in 1..4) {
    $sane = Invoke-Case 'kana'
    if ($sane.Steps['確定した'] -match '今日') { break }
}
if ($sane.Steps['確定した'] -notmatch '今日') { throw "IME が働いていません(欄: $($sane.Steps['確定した']))" }

# 窓を開いてすぐ・エンジンが起動し直してすぐに打った文に，英字が残らないこと
foreach ($mode in 'soon', 'restart') {
    $mixed = 0; $typed = 0
    foreach ($attempt in 1..$Count) {
        $text = (Invoke-Case $mode).Steps['確定した']
        if ($text -match '[a-z]') { if ($text -match '[ぁ-ん一-龠]') { $mixed++ } else { $typed++ } }
    }
    Write-Host "結果 ${mode}: $Count 回のうち，英字と日本語が混ざった $mixed，全部英字のまま $typed"
    [pscustomobject]@{ Mode = $mode; Crashed = 0; Returned = $mixed + $typed; Untested = 0 }
}

foreach ($mode in 'convert', 'live') {
    $crashed = 0; $returned = 0; $untested = 0
    foreach ($attempt in 1..$Count) {
        $case = Invoke-Case $mode
        if (-not $case.Finished) { $crashed++; continue }
        # 組み立てが始まっていなければ数えない
        if (-not $case.Steps['打った'] -or $case.Steps['打った'] -match '^[a-z]+$') { $untested++; continue }
# 消したあとの欄には，あとから打った字だけがあるはず
        if ($case.Steps['次の 1 字'] -notmatch '^[tｔ]$' -or $case.Steps['確定した'] -notmatch '^(図書館|としょかん)$') { $returned++ }
    }
    Write-Host "結果 ${mode}: $Count 回のうち，落ちた $crashed，あとから打った字だけにならなかった $returned，組み立てが始まらず数えない $untested"
    [pscustomobject]@{ Mode = $mode; Crashed = $crashed; Returned = $returned; Untested = $untested }
}
