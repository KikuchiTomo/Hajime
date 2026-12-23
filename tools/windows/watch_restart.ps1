# 再起動の合図(WM_QUERYENDSESSION)が来たら，時刻を書き残して断るウィンドウ．確認用の機械が，尋ねられずに再起動していないかを確かめる
param([Parameter(Mandatory = $true)][string]$Work)
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.ComponentModel.Primitives, System.Windows.Forms.Primitives -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using System.Windows.Forms;
public class Blocker : Form {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool ShutdownBlockReasonCreate(IntPtr window, string reason);
    [DllImport("kernel32.dll")] static extern bool SetProcessShutdownParameters(uint level, uint flags);
    readonly string log;
    public Blocker(string path) { log = path; Text = "hajime-blocker"; Width = 260; Height = 90; StartPosition = FormStartPosition.Manual; Left = 0; Top = 0; ShowInTaskbar = true; SetProcessShutdownParameters(0x3FF, 0); }
    void Write(string text) { File.AppendAllText(log, DateTime.Now.ToString("HH:mm:ss.fff") + " " + text + Environment.NewLine); }
    protected override void OnShown(EventArgs e) { base.OnShown(e); Write("待っている．断る理由の登録 " + ShutdownBlockReasonCreate(Handle, "確認中")); }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x11) { Write("再起動かサインアウトの合図が来た(WM_QUERYENDSESSION " + m.LParam + ")．断る"); m.Result = IntPtr.Zero; return; }
        if (m.Msg == 0x16) { Write("終わりの合図(WM_ENDSESSION " + m.WParam + ")"); }
        base.WndProc(ref m);
    }
}
'@
$form = [Blocker]::new("$Work\restart.log"); $since = Get-Date; $timer = [Windows.Forms.Timer]::new(); $timer.Interval = 1000; $script:seen = @{}
$timer.add_Tick({
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 1073, 1076, 6006, 6008, 109, 13; StartTime = $since } -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not $script:seen[$_.RecordId]) { $script:seen[$_.RecordId] = $true; Add-Content "$Work\restart.log" "$($_.TimeCreated.ToString('HH:mm:ss')) 記録 $($_.Id) $($_.Message -replace '\s+', ' ')" } } })
$timer.Start(); [Windows.Forms.Application]::Run($form)
