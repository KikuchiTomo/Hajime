# 新しい初期設定を，利用者の Windows で動かして写す(確認用)．Windows PowerShell 5.1 で動く．
#   - 入っている Hajime IME には触れない(--offline は，設定・登録・入力方式に書かず，エンジンにもつながない)
#   - マウスのポインターは動かさず，ウィンドウに直接押したことを伝える．画面の大きさと Windows の設定は変えない
#   - 写すのは，初期設定のウィンドウの範囲だけ．ウィンドウが手前に無いときは写さない
param([Parameter(Mandatory = $true)][string]$Program, [Parameter(Mandatory = $true)][string]$Output)
$ErrorActionPreference = 'Stop'; New-Item -ItemType Directory -Force $Output | Out-Null; $Output = (Resolve-Path $Output).Path; $Program = (Resolve-Path $Program).Path
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Win {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr window, uint message, IntPtr first, IntPtr second);
    static IntPtr At(int x, int y) { return (IntPtr)((y << 16) | (x & 0xffff)); }
    public static void Press(IntPtr window, int x, int y) {
        PostMessageW(window, 0x0200, IntPtr.Zero, At(x, y)); System.Threading.Thread.Sleep(80);
        PostMessageW(window, 0x0201, (IntPtr)1, At(x, y)); System.Threading.Thread.Sleep(60);
        PostMessageW(window, 0x0202, IntPtr.Zero, At(x, y));
    }
}
'@
$null = [Win]::SetProcessDPIAware(); $summary = Join-Path $Output 'summary.txt'
function Note([string]$Text) { Write-Host $Text; Add-Content -Encoding UTF8 $summary $Text }
Note "Windows $([Environment]::OSVersion.Version) / $((Get-CimInstance Win32_VideoController | ForEach-Object Name) -join ', ') / SHA-256 $((Get-FileHash $Program).Hash.ToLower())"
# 1. 描くのにかかる時間(ウィンドウは出ない)
$film = Join-Path $Output 'film'; $p = Start-Process $Program -ArgumentList '--setup', '--offline', '--film', '--render-snapshots', "`"$film`"" -PassThru
if (-not $p.WaitForExit(180000)) { $p.Kill(); Note '描く時間の測定が 3 分で終わらない' }
if (Test-Path "$film\film.txt") { Get-Content -Encoding UTF8 "$film\film.txt" | ForEach-Object { Note $_ } }
if (Test-Path $film) { Remove-Item -Recurse -Force $film }
# 2. 本物のウィンドウで，始まりから終わりまで
$app = Start-Process $Program -ArgumentList '--setup', '--offline' -PassThru; $clock = [Diagnostics.Stopwatch]::StartNew(); $script:count = 0; $script:skipped = 0
while ($app.MainWindowHandle -eq [IntPtr]::Zero -and $clock.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 50; $app.Refresh() }
$window = $app.MainWindowHandle; $rect = New-Object Win+RECT; $null = [Win]::GetWindowRect($window, [ref]$rect); $width = $rect.R - $rect.L; $height = $rect.B - $rect.T
Note "ウィンドウが出るまで $($clock.ElapsedMilliseconds) ミリ秒，大きさ $width x $height，位置 $($rect.L),$($rect.T)"
$codec = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$quality = New-Object Drawing.Imaging.EncoderParameters 1; $quality.Param[0] = New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality), 85L
function Save-Frames([double]$Seconds) {
    $until = $clock.Elapsed.TotalSeconds + $Seconds
    while ($clock.Elapsed.TotalSeconds -lt $until -and -not $app.HasExited) {
        if ([Win]::GetForegroundWindow() -eq $window) {
            $image = New-Object Drawing.Bitmap $width, $height; $g = [Drawing.Graphics]::FromImage($image); $g.CopyFromScreen($rect.L, $rect.T, 0, 0, $image.Size); $g.Dispose()
            # 写しているあいだに閉じたか，ほかのウィンドウが手前に来たら，その写しは保存せずに捨てる(後ろの画面が写っているかもしれない)
            if (-not [Win]::IsWindow($window) -or [Win]::GetForegroundWindow() -ne $window) { $image.Dispose(); $script:skipped++; continue }
            $image.Save("$Output\$('{0:d4}' -f $script:count)-$('{0:d6}' -f [int]$clock.ElapsedMilliseconds).jpg", $codec, $quality); $image.Dispose(); $script:count++
        } else { $script:skipped++ }
        Start-Sleep -Milliseconds 60
    }
}
$middle = [int]($width / 2); $line = [int]($height / 2)
Save-Frames 10
foreach ($page in 1..7) {
    [Win]::Press($window, $middle + 365, $line + 237); Save-Frames $(if ($page -in 3, 4) { 7 } else { 3.5 })
    $app.Refresh(); if (-not $app.HasExited) { Note "ページ $page : CPU $([Math]::Round($app.CPU, 1)) 秒 / $([Math]::Round($clock.Elapsed.TotalSeconds, 1)) 秒，メモリー $([int]($app.WorkingSet64 / 1MB)) MB" }
}
[Win]::Press($window, $middle + 340, $line + 237); Save-Frames 4
Note "閉じた: $($app.HasExited)，写した枚数 $script:count，手前に無くて写さなかった回数 $script:skipped"
if (-not $app.HasExited) { $app.Kill() }
# 並べて 1 枚にする
$files = @(Get-ChildItem $Output -Filter '0*.jpg' | Sort-Object Name)
if ($files.Count) {
    $columns = 6; $rows = 8; $w = 400; $h = [int](400 * $height / $width); $sheet = New-Object Drawing.Bitmap ($w * $columns), ($h * $rows); $g = [Drawing.Graphics]::FromImage($sheet)
    for ($i = 0; $i -lt $columns * $rows; $i++) { $image = [Drawing.Image]::FromFile($files[[int]($i * ($files.Count - 1) / ($columns * $rows - 1))].FullName); $g.DrawImage($image, ($i % $columns) * $w, [Math]::Floor($i / $columns) * $h, $w, $h); $image.Dispose() }
    $sheet.Save("$Output\sheet.png"); $g.Dispose(); $sheet.Dispose()
}
Note '終わり'
