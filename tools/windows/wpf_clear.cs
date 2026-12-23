// WPF の TextBox で，組み立て中にアプリが欄を空にしたときの動きを見る(tools/windows/check_wpf_clear.ps1 が組み立てて動かす)．
//   wpf_clear.exe <kana|normal|convert|live|soon|restart>
//     kana     空にせず「kyou」を変換して確定する(IME が働いているかを見る)
//     normal   空にせず，文を打って待ち，変換して確定する(組み立てが途中で終わらないか，待つあいだに欄が何回変わるか)
//     stream <止めるファイル>  止めるファイルができるまで，1 秒おきに「kyou」と Enter を打ち，時刻と欄の文字を書く(更新のあいだも打てるか)
//     learn <ローマ字>  Space を 2 回押した候補を 3 回確定する(学習させる)．1 回目の候補と，選んだ候補を書く
//     first <ローマ字>  Space を 1 回押した候補を書き，取り消す(学習が残っているか)
//     stall    文を打ってからエンジンを 12 秒止め，そのあいだと直後に続きを打つ(出ていた文と，打った字が失われないか)
//     twice <ミリ秒>  エンジンのいないあいだに打ち，起動し直してから指定の時間でもう一度終わらせ，また起動する(同じ文字が 2 度入らないか)
//     stallenter  変換した直後にエンジンを終わらせ，Enter を押す(アプリに余分な改行が入らないか)
//     convert  「koohiimame」を変換してから空にし，次の文を打つ
//     live     変換する前(組み立て中)に空にし，次の文を打つ
//     soon     窓を開いて IME を選んだ直後に打つ(エンジンにつながる前に打った字が，英字のまま残らないか)
//     restart  エンジンを止めて起動し直し，すぐに打つ(同じ)
// 1 行ずつ「段階<タブ>欄の文字」を書く．アプリが落ちれば「終わり」の行が出ない
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;

static class Program {
    static readonly Guid Service = new Guid("eb1c48da-a029-48bc-8f14-9ab36d3f1fbc");
    static readonly Guid Profile = new Guid("240dda33-3137-46f6-86e5-b7eb79b110f4");
    static readonly Guid KeyboardCategory = new Guid("34745c63-b2f0-4784-8b67-5e12c8701a31");

    [ComImport, Guid("71c6e74c-0f28-11d8-a82a-00065b84435c"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ITfInputProcessorProfileMgr {
        void ActivateProfile(uint type, ushort language, ref Guid service, ref Guid profile, IntPtr layout, uint flags);
        void DeactivateProfile(uint type, ushort language, ref Guid service, ref Guid profile, IntPtr layout, uint flags);
        void GetProfile(uint type, ushort language, ref Guid service, ref Guid profile, IntPtr layout, out ProfileInfo info);
        void EnumProfiles(ushort language, out IntPtr profiles);
        void ReleaseInputProcessor(ref Guid service, uint flags);
        void RegisterProfile();
        void UnregisterProfile();
        void GetActiveProfile(ref Guid category, out ProfileInfo info);
    }
    [StructLayout(LayoutKind.Sequential)]
    struct ProfileInfo {
        public uint Type; public ushort Language; public Guid Service; public Guid Profile; public Guid Category;
        public IntPtr Substitute; public uint Caps; public IntPtr Layout; public uint Flags;
    }
    [ComImport, Guid("33c53a50-f456-4884-b049-85fd643ecfed")] class InputProcessorProfiles { }

    [StructLayout(LayoutKind.Sequential)]
    struct KeyInput { public ushort Vk; public ushort Scan; public uint Flags; public uint Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct KeyEvent { [FieldOffset(0)] public uint Type; [FieldOffset(8)] public KeyInput Key; }
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, KeyEvent[] inputs, int size);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint code, uint type);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, StringBuilder name, int length);

    static string argument = "", chosen = "";
    static TextBox box;
    static Window window;

    [DllImport("ntdll.dll")] static extern int NtSuspendProcess(IntPtr process);
    [DllImport("ntdll.dll")] static extern int NtResumeProcess(IntPtr process);
    static System.Diagnostics.Process Engine() {
        foreach (var engine in System.Diagnostics.Process.GetProcesses())
            if (engine.ProcessName == "hajime-engine-host" || engine.ProcessName == "hajime-engine") return engine;
        throw new Exception("エンジンが動いていません");
    }

    // 組み立ての始まりと，確定(TextInput)の回数
    static int started, committed;
    static void Watch() {
        box.AddHandler(TextCompositionManager.PreviewTextInputStartEvent, new TextCompositionEventHandler((sender, e) => started++), true);
        box.AddHandler(TextCompositionManager.PreviewTextInputEvent, new TextCompositionEventHandler((sender, e) => committed++), true);
    }
    static string Counts() { return (string)box.Dispatcher.Invoke(new Func<string>(() => started + "," + committed)); }
    static void Note(string step, string value) { Console.WriteLine(step + "\t" + value); Console.Out.Flush(); }

    static void Press(ushort vk) {
        foreach (uint flags in new uint[] { 0, 2 }) {
            var input = new KeyEvent { Type = 1, Key = new KeyInput { Vk = vk, Scan = (ushort)MapVirtualKeyW(vk, 0), Flags = flags } };
            if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(KeyEvent))) != 1) Log("SendInput の失敗 " + Marshal.GetLastWin32Error());
            Thread.Sleep(15);
        }
        Thread.Sleep(45);
    }
    static void Type(string letters) { foreach (char letter in letters) Press((ushort)char.ToUpperInvariant(letter)); }
    static string Text() { return (string)box.Dispatcher.Invoke(new Func<string>(() => box.Text)); }
    static void Log(string step) {
        string text = box == null ? "" : Text();
        Console.WriteLine(step + "\t" + text);
        Console.Out.Flush();
    }
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    // 前に出ている窓の持ち主(コンソールの窓なら，そのコンソールを使っているプログラム)
    static string Owner() {
        uint identifier;
        GetWindowThreadProcessId(GetForegroundWindow(), out identifier);
        try { var owner = System.Diagnostics.Process.GetProcessById((int)identifier); return owner.ProcessName + (owner.Id == System.Diagnostics.Process.GetCurrentProcess().Id ? "(自分)" : ""); }
        catch (Exception) { return "?" + identifier; }
    }
    // このアプリが読み込んでいる TSF の DLL の場所と，中身の要約
    static string Library() {
        foreach (System.Diagnostics.ProcessModule module in System.Diagnostics.Process.GetCurrentProcess().Modules) {
            if (!module.ModuleName.StartsWith("hajime_tsf", StringComparison.OrdinalIgnoreCase)) continue;
            using (var hash = System.Security.Cryptography.SHA256.Create())
            using (var file = new System.IO.FileStream(module.FileName, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete))
                return BitConverter.ToString(hash.ComputeHash(file)).Replace("-", "") + " " + module.FileName;
        }
        return "なし";
    }
    static string Foreground() {
        var name = new StringBuilder(128);
        GetClassNameW(GetForegroundWindow(), name, name.Capacity);
        return name.ToString();
    }

    static void Activate() {
        var manager = (ITfInputProcessorProfileMgr)new InputProcessorProfiles();
        Guid service = Service, profile = Profile, category = KeyboardCategory;
        // 入力の処理プログラムを，このセッションで，ふだんの入力言語によらず有効にする
        manager.ActivateProfile(1, 0x0411, ref service, ref profile, IntPtr.Zero, 0x20000000 | 0x00000001 | 0x00000004);
        ProfileInfo info;
        manager.GetActiveProfile(ref category, out info);
        Console.WriteLine("選ばれている IME\t" + info.Service + (info.Service == Service ? " (Hajime IME)" : ""));
    }

    static void Run(string mode) {
        Thread.Sleep(1500);
        window.Dispatcher.Invoke(new Action(() => {
            window.Activate(); SetForegroundWindow(new WindowInteropHelper(window).Handle); box.Focus(); Activate();
        }));
        if (mode != "soon") Thread.Sleep(2500);
        Log("始め 前の窓=" + Foreground());
        if (mode == "kana") {
            Type("kyou"); Thread.Sleep(1200); Log("打った");
            Press(0x20); Thread.Sleep(1200); Log("変換した");
            Press(0x0D); Thread.Sleep(500); Log("確定した");
        } else if (mode == "stream") {
            while (!System.IO.File.Exists(argument)) {
                var clock = System.Diagnostics.Stopwatch.StartNew();
                string at = DateTime.Now.ToString("HH:mm:ss.fff");
                Type("kyou"); Thread.Sleep(250); Press(0x0D); Thread.Sleep(150);
                Note("打", at + "\t" + Text() + "\t" + Foreground().Split('[')[0] + " " + Owner());
                window.Dispatcher.Invoke(new Action(() => box.Clear()));
                Thread.Sleep((int)Math.Max(0, 1000 - clock.ElapsedMilliseconds));
            }
        } else if (mode == "learn") {
            for (int i = 0; i < 3; i++) {
                Type(argument); Thread.Sleep(900); Press(0x20); Thread.Sleep(700);
                if (i == 0) Note("1 回目の候補", Text());
                if (i == 0) { Press(0x20); Thread.Sleep(700); chosen = Text(); }
                else for (int j = 0; j < 9 && Text() != chosen; j++) { Press(0x20); Thread.Sleep(500); }
                Press(0x0D); Thread.Sleep(500);
                Note("選んだ候補", Text());
                window.Dispatcher.Invoke(new Action(() => box.Clear())); Thread.Sleep(300);
            }
        } else if (mode == "first") {
            Type(argument); Thread.Sleep(900); Press(0x20); Thread.Sleep(900); Note("候補", Text());
            for (int i = 0; i < 3; i++) { Press(0x1B); Thread.Sleep(200); }
        } else if (mode == "stall") {
            Type("kyouhaiitenki"); Thread.Sleep(1500); Log("打った");
            var engine = Engine();
            Note("止めた", NtSuspendProcess(engine.Handle).ToString());
            Type("d"); Thread.Sleep(12000); Log("止まっているあいだ");
            Type("a"); Thread.Sleep(300); Log("次の 1 字");
            Note("動かした", NtResumeProcess(engine.Handle).ToString());
            Thread.Sleep(4000); Log("待った");
            Press(0x0D); Thread.Sleep(800); Log("確定した");
        } else if (mode == "twice") {
            Type("ka"); Press(0x0D); Thread.Sleep(500);
            window.Dispatcher.Invoke(new Action(() => box.Clear())); Thread.Sleep(200);
            var engine = Engine(); string path = engine.MainModule.FileName;
            engine.Kill(); engine.WaitForExit();
            Type("kyouha"); Log("溜めた");
            var second = System.Diagnostics.Process.Start(path);
            Thread.Sleep(int.Parse(argument));
            // つながって溜めたキーを送ったが，返事はまだ，という瞬間をねらう
            NtSuspendProcess(second.Handle); Thread.Sleep(400); Log("もう一度止めた");
            second.Kill(); second.WaitForExit(); Thread.Sleep(300); Log("もう一度落とした");
            System.Diagnostics.Process.Start(path); Thread.Sleep(9000); Log("待った");
            Press(0x0D); Thread.Sleep(800); Log("確定した");
        } else if (mode == "stallenter") {
            Type("kyouhaiitenki"); Thread.Sleep(1500); Log("打った");
            var engine = Engine(); string path = engine.MainModule.FileName;
            NtSuspendProcess(engine.Handle);
            Press(0x20); Thread.Sleep(500); Log("Space を押した");
            var killed = System.Diagnostics.Stopwatch.StartNew(); engine.Kill(); engine.WaitForExit();
            long gap = killed.ElapsedMilliseconds; Press(0x0D); Thread.Sleep(1000); Note("確定した", Text().Replace("\r", "\\r").Replace("\n", "\\n"));
            Note("エンジンを落としてから Enter まで(ミリ秒)", gap.ToString()); Note("DLL", Library()); System.Diagnostics.Process.Start(path); Thread.Sleep(8000);
        } else if (mode == "normal") {
            Type("kyouhaiitenkidesune");
            string shown = Text(); int changes = 0;
            for (int i = 0; i < 60; i++) {
                Thread.Sleep(50);
                string now = Text();
                if (now != shown) { changes++; shown = now; }
            }
            Log("打った"); Note("待つあいだの変化", changes.ToString());
            Press(0x20); Thread.Sleep(1200); Log("変換した"); Note("確定する前", Counts());
            Press(0x0D); Thread.Sleep(600); Log("確定した"); Note("確定した後", Counts());
        } else if (mode == "soon" || mode == "restart") {
            if (mode == "restart") {
                Type("ka"); Press(0x0D); Thread.Sleep(300);
                foreach (var engine in System.Diagnostics.Process.GetProcesses()) {
                    if (engine.ProcessName != "hajime-engine-host" && engine.ProcessName != "hajime-engine") continue;
                    string path = engine.MainModule.FileName;
                    engine.Kill(); engine.WaitForExit();
                    System.Diagnostics.Process.Start(path);
                }
                Log("起動し直した");
            }
            Type("kyouhaiitenkidesune"); Log("打った"); Thread.Sleep(mode == "restart" ? 12000 : 3000); Log("待った");
            Press(0x0D); Thread.Sleep(600); Log("確定した");
        } else {
            Type("koohiimame"); Thread.Sleep(1500); Log("打った");
            if (mode == "convert") { Press(0x20); Thread.Sleep(1200); Log("変換した"); }
            window.Dispatcher.Invoke(new Action(() => box.Clear())); Log("空にした");
            Thread.Sleep(600); Log("少し待った");
            Type("t"); Thread.Sleep(400); Log("次の 1 字");
            Type("oshokan"); Thread.Sleep(1500); Log("次の文");
            Press(0x0D); Thread.Sleep(600); Log("確定した");
        }
        Log("終わり");
        window.Dispatcher.Invoke(new Action(() => window.Close()));
    }

    [STAThread]
    static int Main(string[] arguments) {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (arguments.Length > 1) argument = arguments[1];
        box = new TextBox { FontSize = 24, AcceptsReturn = true };
        Watch();
        window = new Window { Title = "wpf_clear", Width = 700, Height = 240, Topmost = true, Content = box };
        window.Loaded += (sender, e) => {
            var worker = new Thread(() => Run(arguments[0])) { IsBackground = true };
            worker.Start();
        };
        new Application().Run(window);
        return 0;
    }
}
