# 更新のあとの「再起動しますか」の確認を，本物のウィンドウで確かめる(確認用)．
#   y・Enter では再起動せず，「再起動する」を押すと，強制でない再起動が始まること(断るウィンドウを置いて，機械は止めない)
param([Parameter(Mandatory = $true)][string]$Program, [Parameter(Mandatory = $true)][string]$Output, [switch]$Press)
$ErrorActionPreference = 'Stop'; Start-Transcript -Path (Join-Path $env:RUNNER_TEMP "question-$PID.txt") | Out-Null; New-Item -ItemType Directory -Force $Output | Out-Null; $Output = (Resolve-Path $Output).Path; $Program = (Resolve-Path $Program).Path
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
function Save([string]$Name) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = [Drawing.Bitmap]::new($b.Width, $b.Height); [Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$Output\$Name.png"); $i.Dispose() }
function Buttons([int]$Id) { $root = [Windows.Automation.AutomationElement]::RootElement; $w = $root.FindFirst('Children', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $Id)); if (-not $w) { return @() }
    Write-Host "ウィンドウ [$($w.Current.Name)]: $(($w.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) -join ' / ')"
    @($w.FindAll('Descendants', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button))) }
$copy = Join-Path $env:RUNNER_TEMP 'restart'; New-Item -ItemType Directory -Force $copy | Out-Null
$blocker = Start-Process pwsh -ArgumentList '-NoProfile', '-STA', '-File', (Join-Path $PSScriptRoot 'watch_restart.ps1'), '-Work', $copy -PassThru
foreach ($i in 1..60) { if (Test-Path "$copy\restart.log") { break }; Start-Sleep -Milliseconds 500 }; Get-Content "$copy\restart.log"
if (-not $Press) {
$app = Start-Process $Program -ArgumentList '--updated' -PassThru; Start-Sleep 3; Save 'question'; $null = Buttons $app.Id
$shell = New-Object -ComObject WScript.Shell; $null = $shell.AppActivate($app.Id); Start-Sleep 1
[Windows.Forms.SendKeys]::SendWait('yarn'); Start-Sleep 1; Write-Host "文字を打ったあと: $(if ($app.HasExited) { 'だめ: 閉じた' } else { 'ok: 開いたまま' })"
[Windows.Forms.SendKeys]::SendWait('{ENTER}'); Start-Sleep 5; Write-Host "Enter のあと: $(if ($app.HasExited) { 'ok: 閉じた' } else { 'だめ: 開いたまま' })，再起動の合図 $(@(Select-String 'QUERYENDSESSION' "$copy\restart.log").Count) 回"
Stop-Transcript | Out-Null; Copy-Item (Join-Path $env:RUNNER_TEMP "question-$PID.txt") "$Output\keys.txt"; exit 0 }
$app = Start-Process $Program -ArgumentList '--updated' -PassThru; Start-Sleep 3
$button = Buttons $app.Id | Where-Object { $_.Current.Name -eq '再起動する' } | Select-Object -First 1
Write-Host "「再起動する」を押す: $($null -ne $button)"; $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
Start-Sleep 8; Get-Content "$copy\restart.log" | Tee-Object "$Output\restart.log"; Save 'after'; Write-Host 'ここまで動いている'
