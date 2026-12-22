# 設定の画面を本物のウィンドウで開き，左の一覧からページを順に選んで，画面をそのまま写す．
# 見本の書き出し(--render-snapshots)は入力欄の文字を自分で描くので，入力欄の案内の文字が画面に出ているかはこちらで見る．
# 利用者の操作と同じ道筋にするため，ページは UI Automation で選ぶ．エンジンにはつながず，見本の値で開く．
#   -Exe <hajime-settings.exe> -Output <書き出し先> -Sequences "アプリ毎の設定","英語と日本語>アプリ毎の設定"
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Output,
    [Parameter(Mandatory)] [string[]] $Sequences,
    [int] $Wait = 900
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
New-Item -ItemType Directory -Force $Output | Out-Null
$automation = [System.Windows.Automation.AutomationElement]
$scope = [System.Windows.Automation.TreeScope]

function Save-Window($window, $path) {
    $rect = $window.Current.BoundingRectangle
    $bitmap = [System.Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen([int]$rect.X, [int]$rect.Y, 0, 0, $bitmap.Size)
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose()
    $bitmap.Dispose()
}

$number = 0
foreach ($sequence in $Sequences) {
    $number++
    $env:HAJIME_FIELD_LOG = Join-Path (Resolve-Path $Output) "fields-$number.txt"
    $process = Start-Process -FilePath $Exe -ArgumentList '--offline', '--theme', 'light' -PassThru
    try {
        $window = $null
        for ($i = 0; $i -lt 100 -and -not $window; $i++) {
            Start-Sleep -Milliseconds 100
            $process.Refresh()
            if ($process.MainWindowHandle -ne 0) { $window = $automation::FromHandle($process.MainWindowHandle) }
        }
        if (-not $window) { throw "設定の画面が開かない: $sequence" }
        Start-Sleep -Milliseconds 1500
        $step = 0
        foreach ($page in $sequence.Split('>')) {
            $step++
            $byName = [System.Windows.Automation.PropertyCondition]::new($automation::NameProperty, $page)
            $selectable = [System.Windows.Automation.PropertyCondition]::new($automation::IsSelectionItemPatternAvailableProperty, $true)
            $item = $window.FindFirst($scope::Descendants, [System.Windows.Automation.AndCondition]::new($byName, $selectable))
            if (-not $item) { throw "一覧に無いページ: $page" }
            $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Milliseconds $Wait
            "$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() % 1000000) SHOT $page" | Add-Content (Join-Path $Output "fields-$number.txt")
            Save-Window $window (Join-Path $Output "window-$number-$step.png")
            Write-Output "window-$number-$step.png: $sequence の $page"
        }
    }
    finally {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
}
