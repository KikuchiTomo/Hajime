# 再起動の合図(WM_QUERYENDSESSION)が来たら，その場で GitHub(この枝のコミットの状態欄)に 1 行送り，断るウィンドウ．
# 確認用の機械は，消えると手元の記録も失うので，3 秒ごとに，生きていることと Windows Installer の様子も送る
param([Parameter(Mandatory = $true)][string]$Work)
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.ComponentModel.Primitives, System.Windows.Forms.Primitives, System.Net.Http, System.Net.Primitives, System.Private.Uri, System.Threading, System.Diagnostics.Process, System.Linq, System.Collections, System.Net.Requests, System.Runtime -TypeDefinition @'
using System; using System.IO; using System.Net.Http; using System.Runtime.InteropServices; using System.Text; using System.Windows.Forms;
public static class Report {
    static readonly HttpClient client = new HttpClient { Timeout = TimeSpan.FromSeconds(4) };
    public static string Url, Token, Path;
    public static void Send(string context, string text) {
        string line = DateTime.Now.ToString("HH:mm:ss.fff") + " " + text;
        try { File.AppendAllText(Path, context + " " + line + Environment.NewLine); } catch { }
        try {
            var request = new HttpRequestMessage(HttpMethod.Post, Url);
            request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + Token); request.Headers.TryAddWithoutValidation("User-Agent", "check"); request.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            var cut = line.Length > 138 ? line.Substring(0, 138) : line;
            var json = "{\"state\":\"pending\",\"context\":\"" + context + "\",\"description\":\"" + cut.Replace("\\", "/").Replace("\"", "'") + "\"}";
            request.Content = new StringContent(json, Encoding.UTF8, "application/json");
            var answer = client.SendAsync(request).GetAwaiter().GetResult();
            if (!answer.IsSuccessStatusCode) File.AppendAllText(Path, "送れない " + (int)answer.StatusCode + Environment.NewLine);
        } catch (Exception e) { try { File.AppendAllText(Path, "送れない " + e.GetBaseException().Message + Environment.NewLine); } catch { } }
    }
}
public class Blocker : Form {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool ShutdownBlockReasonCreate(IntPtr window, string reason);
    [DllImport("kernel32.dll")] static extern bool SetProcessShutdownParameters(uint level, uint flags);
    public Blocker() { Text = "hajime-blocker"; Width = 260; Height = 90; StartPosition = FormStartPosition.Manual; Left = 0; Top = 0; SetProcessShutdownParameters(0x3FF, 0); }
    protected override void OnShown(EventArgs e) { base.OnShown(e); ShutdownBlockReasonCreate(Handle, "確認中"); Report.Send("restart-signal", "waiting"); }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x11) { Report.Send("restart-signal", "WM_QUERYENDSESSION " + m.LParam); m.Result = IntPtr.Zero; return; }
        if (m.Msg == 0x16) { Report.Send("restart-end", "WM_ENDSESSION " + m.WParam); }
        base.WndProc(ref m);
    }
}
'@
[Report]::Url = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"; [Report]::Token = $env:GH_TOKEN; [Report]::Path = "$Work\restart.log"
# 生きていることの知らせは別のスレッドで送る(合図を受けるほうを待たせない)
$beat = [PowerShell]::Create().AddScript({
    param($since)
    $seen = @{}
    while ($true) {
        $installers = @(Get-CimInstance Win32_Process -Filter "Name='msiexec.exe'" | ForEach-Object { "$($_.ProcessId)$(if ($_.CommandLine -match '/passive') { 'p' } elseif ($_.CommandLine -match '/V') { 's' })" }) -join ' '
        $last = Get-ChildItem "$env:TEMP\MSI*.LOG" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
        $tail = if ($last) { try { $f = [IO.File]::Open($last.FullName, 'Open', 'Read', 'ReadWrite'); $f.Seek([Math]::Max(0, $f.Length - 600), 'Begin') | Out-Null; $r = [IO.StreamReader]::new($f, [Text.Encoding]::Unicode); $x = $r.ReadToEnd(); $r.Dispose(); (($x -split "`n") | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim() } catch { '' } }
        [Report]::Send('heartbeat', "msi[$installers] $tail")
        Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074, 1073, 41, 6008, 109, 13; StartTime = $since } -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $seen[$_.RecordId]) { $seen[$_.RecordId] = $true; [Report]::Send('restart-event', "$($_.Id) $($_.Message -replace '\s+', ' ')") } }
        Start-Sleep 2
    }
}).AddArgument((Get-Date))
$null = $beat.BeginInvoke()
[Windows.Forms.Application]::Run([Blocker]::new())
