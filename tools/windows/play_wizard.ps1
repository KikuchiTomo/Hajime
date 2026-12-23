# 初期設定を本物のウィンドウで動かして写す(確認用)
param([Parameter(Mandatory = $true)][string]$Program, [Parameter(Mandatory = $true)][string]$Output)
$ErrorActionPreference = 'Stop'; New-Item -ItemType Directory -Force $Output | Out-Null; $Output = (Resolve-Path $Output).Path; $Program = (Resolve-Path $Program).Path
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Mouse {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SystemParametersInfoW(uint action, uint first, IntPtr second, uint flags);
    public static bool Animate() { return SystemParametersInfoW(0x1043, 0, (IntPtr)1, 3); }
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, uint data, IntPtr extra);
    public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(60); mouse_event(2, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(40); mouse_event(4, 0, 0, 0, IntPtr.Zero); }
}
'@
$null = [Mouse]::SetProcessDPIAware(); Write-Host "動きの設定を入れた: $([Mouse]::Animate())"
# 描くのにかかる時間(絵を書き出さないコマの時間)
$film = Join-Path $Output 'film'; $p = Start-Process $Program -ArgumentList '--setup', '--offline', '--film', '--render-snapshots', $film -PassThru -Wait
Get-Content "$film\film.txt" -ErrorAction SilentlyContinue | Tee-Object "$Output\film.txt"; Remove-Item -Recurse -Force $film -ErrorAction SilentlyContinue
try { Set-DisplayResolution -Width 1920 -Height 1080 -Force } catch { Write-Host "画面の大きさを変えられません: $_" }
Start-Sleep 2
$bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds; Write-Host "画面 $($bounds.Width) x $($bounds.Height)"
$app = Start-Process $Program -ArgumentList '--setup', '--offline' -PassThru
$clock = [Diagnostics.Stopwatch]::StartNew(); $count = 0; $codec = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
$quality = [Drawing.Imaging.EncoderParameters]::new(1); $quality.Param[0] = [Drawing.Imaging.EncoderParameter]::new([Drawing.Imaging.Encoder]::Quality, 85L)
function Save-Frames([double]$Seconds) {
    $until = $clock.Elapsed.TotalSeconds + $Seconds
    while ($clock.Elapsed.TotalSeconds -lt $until -and -not $app.HasExited) {
        $image = [Drawing.Bitmap]::new($bounds.Width, $bounds.Height); $g = [Drawing.Graphics]::FromImage($image); $g.CopyFromScreen(0, 0, 0, 0, $image.Size); $g.Dispose()
        $image.Save("$Output\$('{0:d4}' -f $script:count)-$('{0:d6}' -f [int]$clock.ElapsedMilliseconds).jpg", $codec, $quality); $image.Dispose(); $script:count++
        Start-Sleep -Milliseconds 60
    }
}
$area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $middle = $area.X + $area.Width / 2; $height = $area.Y + $area.Height / 2; Write-Host "使える範囲 $area"
Save-Frames 10
foreach ($page in 1..7) { [Mouse]::Click($middle + 365, $height + 237); Save-Frames $(if ($page -eq 3) { 7 } elseif ($page -eq 4) { 7 } else { 3.5 }); $usage = Get-Process -Id $app.Id -ErrorAction SilentlyContinue; if ($usage) { Write-Host "ページ $page : CPU $([Math]::Round($usage.CPU, 1)) 秒 / $([Math]::Round($clock.Elapsed.TotalSeconds, 1)) 秒，メモリー $([int]($usage.WorkingSet64 / 1MB)) MB" } }
# 「使用を開始」
[Mouse]::Click($middle + 340, $height + 237); Save-Frames 4
Write-Host "終わった: $($app.HasExited)，写した枚数 $count"; if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
