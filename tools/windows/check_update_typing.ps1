# 更新のあいだも打てるかを，実機で測る．1 秒おきに，前に出ている入力欄に「kyou」と Enter を打ち，漢字にならなかった時間を出す．
# メモ帳などを開いて日本語入力にし，この道具を動かしてから 5 秒以内にその窓を前に出す．終わるまでほかの窓に移らない．
# インストーラーは，測り始める前に管理者の PowerShell に貼っておき，測り始めたら別の画面かリモートから動かす
#
# 使い方: tools/windows/check_update_typing.ps1 [-Minutes 15] [-Output 記録.csv]
#   入力欄の文字は UI オートメーションで読む．打ったのは決まった語だけで，ほかの窓の文字は読まない
param([int]$Minutes = 15, [string]$Output = "$env:TEMP\hajime-update-typing.csv")

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms

function Read-Field {
    $element = [Windows.Automation.AutomationElement]::FocusedElement
    $pattern = $null
    if ($element.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern, [ref]$pattern)) { return $pattern.DocumentRange.GetText(-1) }
    if ($element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern, [ref]$pattern)) { return $pattern.Current.Value }
    throw '前に出ている窓の入力欄を読めません'
}

Write-Host '5 秒以内に，測る窓の入力欄を前に出してください'
Start-Sleep -Seconds 5
$window = [Windows.Automation.AutomationElement]::FocusedElement.Current.ProcessId
$clock = [Diagnostics.Stopwatch]::StartNew()
$rows = @()
while ($clock.Elapsed.TotalMinutes -lt $Minutes) {
    $start = $clock.ElapsedMilliseconds
    if ([Windows.Automation.AutomationElement]::FocusedElement.Current.ProcessId -ne $window) {
        $result = '別の窓'
    } else {
        $before = (Read-Field).Length
        [Windows.Forms.SendKeys]::SendWait('kyou')
        Start-Sleep -Milliseconds 400
        [Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Start-Sleep -Milliseconds 150
        $text = Read-Field
        $added = if ($text.Length -gt $before) { $text.Substring($before).Trim() } else { '' }
        $result = if ($added -match '今日') { '漢字' } elseif ($added -match 'きょう') { 'かな' } elseif ($added -match 'kyou') { '英字' } else { 'ほか' }
    }
    $rows += [pscustomobject]@{ 時刻 = (Get-Date).ToString('HH:mm:ss.fff'); 経過ミリ秒 = $start; 結果 = $result }
    $rows[-1] | Export-Csv -Path $Output -Append -NoTypeInformation -Encoding utf8
    Start-Sleep -Milliseconds ([Math]::Max(0, 1000 - ($clock.ElapsedMilliseconds - $start)))
}

# 漢字にならなかった続きごとに，直前の漢字から次の漢字までの時間を出す
$lastGood = $null; $worst = 0
foreach ($row in $rows) {
    if ($row.結果 -eq '漢字') {
        if ($null -ne $lastGood) { $worst = [Math]::Max($worst, $row.経過ミリ秒 - $lastGood) }
        $lastGood = $row.経過ミリ秒
    }
}
$rows | Group-Object 結果 | ForEach-Object { Write-Host "$($_.Name): $($_.Count) 回" }
Write-Host "漢字と漢字のあいだの最長: $worst ミリ秒(ふだんは 1000 ほど．これを引いたものが，打てなかった時間)"
Write-Host "記録: $Output"
