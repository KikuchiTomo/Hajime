# WPF の TextBox で，組み立て中にアプリが欄を空にしても，アプリが落ちず，消えた文字が戻らないことを確かめる(wpf_clear.cs)．
# Hajime IME を入れて，エンジンが動いている環境で動かす．落ちた回と，文字が戻った回の数を返す
#
# 使い方: tools/windows/check_wpf_clear.ps1 -Work <作業フォルダ> [-Count 5] [-Mode normal,convert,live]
param([Parameter(Mandatory = $true)][string]$Work, [int]$Count = 5, [string[]]$Mode = @('normal', 'soon', 'restart', 'convert', 'live'))

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$program = Join-Path $Work 'wpf_clear.exe'
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
& "$framework\csc.exe" /nologo /codepage:65001 /target:exe "/out:$program" "/lib:$framework\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll /r:System.Xaml.dll (Join-Path $PSScriptRoot 'wpf_clear.cs') | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'wpf_clear.cs を組み立てられませんでした' }

[Console]::OutputEncoding = [Text.Encoding]::UTF8
function Invoke-Case([string]$Name, [string]$Argument) {
    $lines = @(& $program $Name $Argument)
    $code = $LASTEXITCODE
    Write-Host "--- $Name $Argument 終了コード 0x$('{0:X8}' -f $code)"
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

# ふつうに打って変換して確定するあいだ，組み立ては 1 回だけ始まり，Enter を押すまで終わらず，見えていたとおりに確定すること
if ('normal' -in $Mode) {
    $crashed = 0; $broken = 0; $changes = @()
    foreach ($attempt in 1..$Count) {
        $case = Invoke-Case 'normal'
        if (-not $case.Finished) { $crashed++; continue }
        $steps = $case.Steps
        $changes += $steps['待つあいだの変化']
        if ($steps['確定する前'] -ne '1,0' -or $steps['確定した後'] -ne '1,1' -or $steps['変換した'] -ne $steps['確定した'] -or $steps['確定した'] -notmatch '今日') { $broken++ }
    }
    Write-Host "結果 normal: $Count 回のうち，落ちた $crashed，組み立てが途中で終わったか確定の文字が違う $broken，待つあいだの変化 $($changes -join ' ')"
    [pscustomobject]@{ Mode = 'normal'; Crashed = $crashed; Returned = $broken; Untested = 0 }
}

# エンジンが止まっても，出ていた文と，そのあと打った字が失われないこと．Enter がアプリの改行にならないこと
foreach ($current in 'stall', 'stallenter' | Where-Object { $_ -in $Mode }) {
    $crashed = 0; $lost = 0
    foreach ($attempt in 1..$Count) {
        $case = Invoke-Case $current
        if (-not $case.Finished) { $crashed++; continue }
        $before = $case.Steps['打った']; $final = $case.Steps['確定した']
        $good = if ($current -eq 'stall') { $before -and $final.StartsWith($before) -and $final -match '(だ|da|ｄａ)$' } else { $final -and $final -notmatch '\\[rn]' }
        if (-not $good) { $lost++ }
    }
    Write-Host "結果 ${current}: $Count 回のうち，落ちた $crashed，文字が失われたか余分な改行が入った $lost"
    [pscustomobject]@{ Mode = $current; Crashed = $crashed; Returned = $lost; Untested = 0 }
}

# つながって溜めたキーを送った直後に，もう一度エンジンが落ちても，同じ文字が 2 度入らず，失われもしないこと．
# 落とす瞬間は決められないので，起動からの時間を少しずつ変えて試す
if ('twice' -in $Mode) {
    $crashed = 0; $wrong = 0; $delays = 200, 400, 600, 700, 800, 900, 1000, 1100, 1200, 1300, 1400, 1600, 1800, 2100, 2500
    foreach ($delay in $delays) {
        $case = Invoke-Case 'twice' $delay
        if (-not $case.Finished) { $crashed++; continue }
        if ($case.Steps['確定した'] -notmatch '^(今日は|きょうは|kyouha)$') { $wrong++; Write-Host "    だめ: $delay ミリ秒で [$($case.Steps['確定した'])]" }
    }
    Write-Host "結果 twice: $($delays.Count) 回のうち，落ちた $crashed，文字が失われたか重なった $wrong"
    [pscustomobject]@{ Mode = 'twice'; Crashed = $crashed; Returned = $wrong; Untested = 0 }
}

# 窓を開いてすぐ・エンジンが起動し直してすぐに打った文に，英字が残らないこと
foreach ($current in 'soon', 'restart' | Where-Object { $_ -in $Mode }) {
    $mixed = 0; $typed = 0
    foreach ($attempt in 1..$Count) {
        $text = (Invoke-Case $current).Steps['確定した']
        if ($text -match '[a-z]') { if ($text -match '[ぁ-ん一-龠]') { $mixed++ } else { $typed++ } }
    }
    Write-Host "結果 ${current}: $Count 回のうち，英字と日本語が混ざった $mixed，全部英字のまま $typed"
    [pscustomobject]@{ Mode = $current; Crashed = 0; Returned = $mixed + $typed; Untested = 0 }
}

foreach ($current in 'convert', 'live' | Where-Object { $_ -in $Mode }) {
    $crashed = 0; $returned = 0; $untested = 0
    foreach ($attempt in 1..$Count) {
        $case = Invoke-Case $current
        if (-not $case.Finished) { $crashed++; continue }
        # 組み立てが始まっていなければ数えない
        if (-not $case.Steps['打った'] -or $case.Steps['打った'] -match '^[a-z]+$') { $untested++; continue }
        # 消したあとの欄には，あとから打った字だけがあるはず
        if ($case.Steps['次の 1 字'] -notmatch '^[tｔ]$' -or $case.Steps['確定した'] -notmatch '^(図書館|としょかん)$') { $returned++ }
    }
    Write-Host "結果 ${current}: $Count 回のうち，落ちた $crashed，あとから打った字だけにならなかった $returned，組み立てが始まらず数えない $untested"
    [pscustomobject]@{ Mode = $current; Crashed = $crashed; Returned = $returned; Untested = $untested }
}
