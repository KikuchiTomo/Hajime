// WPF の TextBox で，組み立て中にアプリが欄を空にしたときの動きを見る(tools/windows/check_wpf_clear.ps1 が組み立てて動かす)．
//   wpf_clear.exe <kana|normal|convert|live|soon|restart>
//     kana     空にせず「kyou」を変換して確定する(IME が働いているかを見る)
//     normal   空にせず，文を打って待ち，変換して確定する(組み立てが途中で終わらないか，待つあいだに欄が何回変わるか)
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

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string name, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string name, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr window, uint message, IntPtr length, StringBuilder text);
    // 画面のスレッドが応えるまでの時間．打つ側が待たされる長さになる
    static readonly List<double> blocked = new List<double>();
    static void WatchScreen() {
        var thread = new Thread(() => {
            while (true) {
                var clock = System.Diagnostics.Stopwatch.StartNew();
                try { box.Dispatcher.Invoke(new Action(() => { }), System.Windows.Threading.DispatcherPriority.Normal); } catch { return; }
                lock (blocked) blocked.Add(clock.Elapsed.TotalMilliseconds);
                Thread.Sleep(5);
            }
        }); thread.IsBackground = true; thread.Start();
    }
    static void NoteScreen() {
        lock (blocked) {
            blocked.Sort(); double total = 0; int longs = 0; foreach (double value in blocked) if (value > 60) { longs++; total += value; }
            Console.WriteLine("画面\t最長 " + blocked[blocked.Count - 1].ToString("0") + " ms，60 ms を超えた回 " + longs + "(合わせて " + total.ToString("0") + " ms)"); Console.Out.Flush();
        }
    }
    [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern uint SuspendThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern bool QueryThreadCycleTime(IntPtr thread, out ulong cycles);
    // エンジンで計算しているスレッドを止める．dispatchMain のあとは最初のスレッドが終わっていて，メインの仕事はほかのスレッドで動くので，
    // 起動の早さではなく，いま周期の数がいちばん増えているスレッドを選ぶ
    static IntPtr StopBusy(out string note) {
        note = "エンジンが見つかりません"; var clock = System.Diagnostics.Stopwatch.StartNew();
        var last = new System.Collections.Generic.Dictionary<int, ulong>(); var handles = new System.Collections.Generic.Dictionary<int, IntPtr>();
        while (clock.ElapsedMilliseconds < 5000) {
            foreach (var engine in System.Diagnostics.Process.GetProcesses()) {
                if (engine.ProcessName != "hajime-engine-host" && engine.ProcessName != "hajime-engine") continue;
                ulong most = 0; int chosen = 0;
                foreach (System.Diagnostics.ProcessThread one in engine.Threads) {
                    IntPtr handle; if (!handles.TryGetValue(one.Id, out handle)) { handle = OpenThread(0x0002 | 0x0040, false, (uint)one.Id); handles[one.Id] = handle; }
                    ulong now; if (handle == IntPtr.Zero || !QueryThreadCycleTime(handle, out now)) continue;
                    ulong old; if (last.TryGetValue(one.Id, out old) && now - old > most) { most = now - old; chosen = one.Id; }
                    last[one.Id] = now;
                }
                note = "いちばん増えたのは " + most / 1000 + " 千周期";
                if (most > 10000000 && SuspendThread(handles[chosen]) != uint.MaxValue) { note = "止めたスレッド " + chosen + "(直前に " + most / 1000000 + " 百万周期，探し始めて " + clock.ElapsedMilliseconds + " ms)"; return handles[chosen]; }
            }
            Thread.Sleep(30);
        }
        return IntPtr.Zero;
    }
    [DllImport("ntdll.dll")] static extern int NtSuspendProcess(IntPtr process);
    [DllImport("ntdll.dll")] static extern int NtResumeProcess(IntPtr process);
    static TextBox box, plain, scoped;
    static PasswordBox secret;
    static string expected = "abc";
    static string OtherText() {
        return (string)box.Dispatcher.Invoke(new Func<string>(() => "ふつう=[" + plain.Text + "] 秘密の欄A(" + Check(secret.Password) + ") 秘密の欄B(" + Check(scoped.Text) + ")"));
    }
    // 秘密の欄は，値を出さず，字数と，あとから打った字だけか・前の文が混ざったかだけを出す
    static string Check(string value) {
        if (value != "" && value == expected) return value.Length + " 字，打った字だけ";
        bool mixed = false;
        foreach (char letter in value) if ("abc".IndexOf(char.ToLowerInvariant(letter)) < 0) mixed = true;
        return value.Length + " 字，" + (value == "abc" ? "打った字だけ" : value == "" ? "空" : mixed ? "前の文が混ざった" : "打った字の一部");
    }
    static void Others(string step) { Console.WriteLine(step + "\t" + OtherText()); Console.Out.Flush(); }
    static Window window;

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
            if (gap < 0) Thread.Sleep(15);
        }
        if (gap != 0) Thread.Sleep(gap < 0 ? 45 : gap);
    }
    // 負でなければ，押してすぐ離し，次のキーまでこれだけ空ける(ミリ秒)
    static int gap = -1;
    static readonly bool limited = Environment.GetEnvironmentVariable("HAJIME_LIMITED") == "1";
    static void Reset() {
        gap = -1;
        if (formBox != null) {
            formBox.Invoke(new Action(() => { form.Activate(); SetForegroundWindow(form.Handle); formBox.Focus(); formBox.Clear(); }));
            Thread.Sleep(1200); return;
        }
        window.Dispatcher.Invoke(new Action(() => { window.Activate(); box.Focus(); box.Clear(); plain.Clear(); secret.Clear(); scoped.Clear(); moved = 0; started = committed = 0; }));
        Thread.Sleep(1200);
    }
    static void StartEngine(bool start) {
        foreach (var engine in System.Diagnostics.Process.GetProcesses()) {
            if (engine.ProcessName != "hajime-engine-host" && engine.ProcessName != "hajime-engine") continue;
            enginePath = engine.MainModule.FileName; engine.Kill(); engine.WaitForExit();
        }
        if (start) System.Diagnostics.Process.Start(enginePath);
    }
    static string enginePath;
    static int moved;
    static void Hold(ushort vk, bool up) {
        var input = new KeyEvent { Type = 1, Key = new KeyInput { Vk = vk, Scan = (ushort)MapVirtualKeyW(vk, 0), Flags = up ? 2u : 0u } };
        SendInput(1, new[] { input }, Marshal.SizeOf(typeof(KeyEvent))); Thread.Sleep(15);
    }
    static void Type(string letters) { foreach (char letter in letters) Press((ushort)char.ToUpperInvariant(letter)); }
    static System.Windows.Forms.Form form;
    static System.Windows.Forms.TextBox formBox;
    static void OpenForm() {
        var ready = new ManualResetEvent(false);
        var thread = new Thread(() => {
            formBox = new System.Windows.Forms.TextBox { Multiline = true, Dock = System.Windows.Forms.DockStyle.Fill };
            form = new System.Windows.Forms.Form { Text = "form", Width = 600, Height = 300, TopMost = true };
            form.Controls.Add(formBox); form.Shown += (sender, e) => { form.Activate(); SetForegroundWindow(form.Handle); formBox.Focus(); Activate(); ready.Set(); };
            System.Windows.Forms.Application.Run(form);
        }); thread.SetApartmentState(ApartmentState.STA); thread.IsBackground = true; thread.Start(); ready.WaitOne(); Thread.Sleep(3000);
    }
    static string Text() { if (formBox != null) return (string)formBox.Invoke(new Func<string>(() => formBox.Text)); return (string)box.Dispatcher.Invoke(new Func<string>(() => box.Text)); }
    static void Log(string step) {
        string text = box == null ? "" : Text();
        Console.WriteLine(step + "\t" + text);
        Console.Out.Flush();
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
            window.Activate(); SetForegroundWindow(new WindowInteropHelper(window).Handle); box.Focus(); if (!mode.StartsWith("edgeplain-")) Activate();
        }));
        if (mode != "soon") Thread.Sleep(2500);
        Log("始め 前の窓=" + Foreground());
        bool watches = mode == "slow" || mode == "stop" || mode.StartsWith("move-") || mode.StartsWith("fast1-"); if (watches) WatchScreen();
        if (mode == "kana") {
            Type("kyou"); Thread.Sleep(1200); Log("打った");
            Press(0x20); Thread.Sleep(1200); Log("変換した");
            Press(0x0D); Thread.Sleep(500); Log("確定した");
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
        } else if (mode.StartsWith("fast-") || mode.StartsWith("fast1-") || mode.StartsWith("enter-")) {
            // enter- は，Tab の代わりに，アプリが 2 つ目の Enter で次の欄へ移る画面
            // Enter，Tab，続けて字を，返事を待たずに打つ．fast-<間隔>-<A か B>．元の欄に入った字の数を出す
            int interval = int.Parse(mode.Split('-')[1]); Control other = mode.EndsWith("A") ? (Control)secret : scoped;
            window.Dispatcher.Invoke(new Action(() => { foreach (var field in new Control[] { plain, secret, scoped }) field.IsTabStop = field == other; }));
            bool byEnter = mode.StartsWith("enter-");
            if (byEnter) window.Dispatcher.Invoke(new Action(() => { box.AcceptsReturn = false; box.KeyDown += (sender, e) => { if (e.Key == Key.Enter) { other.Focus(); e.Handled = true; } }; }));
            int bad = 0, letters = 0, stuck = 0; expected = "aabbbcdefgh"; int broken = 0;
            int times = mode.StartsWith("fast1-") ? 1 : 20;
            for (int i = 1; i <= times; i++) {
                Reset(); gap = interval;
                Type("kyouhaiitenkidesune"); Press(0x0D); Press(byEnter ? (ushort)0x0D : (ushort)0x09); Type(expected);
                gap = -1; Thread.Sleep(limited ? 25000 : 3000);
                string text = Text();
                // 文は「ね」で終わる．そのあとにあるのが，続けて打った字
                int end = text.LastIndexOf('ね'); int extra = end < 0 ? -1 : text.Length - end - 1;
                bool there = (bool)window.Dispatcher.Invoke(new Func<bool>(() => other.IsKeyboardFocusWithin));
                if (extra != 0) { bad++; letters += Math.Max(extra, 0); } if (!there) stuck++;
                string landed = (string)window.Dispatcher.Invoke(new Func<string>(() => other == secret ? secret.Password : scoped.Text));
                if (landed != expected) broken++;
                Console.WriteLine("  " + i + "\t元の欄 " + text.Replace("\r\n", "/") + "\t元の欄に入った字 " + extra + "\t移った " + there + "\t" + OtherText()); Console.Out.Flush();
            }
            Console.WriteLine("まとめ\t" + mode + " " + times + " 回のうち，元の欄に字が入った " + bad + " 回(計 " + letters + " 字)，Tab で移らなかった " + stuck + " 回，移った先の字が打ったとおりでない " + broken + " 回"); Console.Out.Flush();
        } else if (mode.StartsWith("order-") || mode.StartsWith("form-")) {
            if (mode.StartsWith("form-")) OpenForm();
            // いろいろなキーを混ぜて続けて打ち，ゆっくり打ったときと同じになるか．order-<間隔>
            int interval = int.Parse(mode.Split('-')[1]); string right = null; int wrong = 0;
            for (int i = 0; i <= 20; i++) {
                Reset(); gap = i == 0 ? 600 : interval;
                Type("kana"); Press(0x0D); Press(0x0D);
                Type("sora"); Press(0x0D); Press(0x25); Press(0x08); Type("umi"); Press(0x0D); Press(0x27); Press(0x0D);
                Type("yama"); Press(0x0D); Press(0x26); Press(0x23); Type("kawa"); Press(0x0D);
                gap = -1; Thread.Sleep(limited ? 40000 : 3000);
                string text = Text().Replace("\r\n", "/");
                if (i == 0) { right = text; Console.WriteLine("  ゆっくり\t" + text); }
                else if (text != right) { wrong++; Console.WriteLine("  " + i + "\t" + text); }
                Console.Out.Flush();
            }
            Console.WriteLine("まとめ\t" + mode + " 20 回のうち，ゆっくり打ったときと違う " + wrong + " 回"); Console.Out.Flush();
        } else if (mode == "stop") {
            // エンジンを 12 秒止めているあいだに，Enter，Tab，字を打つ．つなぎ直しが先に働いて，文字が残るか
            window.Dispatcher.Invoke(new Action(() => { foreach (var field in new Control[] { plain, secret, scoped }) field.IsTabStop = field == plain; }));
            for (int i = 1; i <= 5; i++) {
                Reset(); Type("kyouhaiitenkidesune"); Thread.Sleep(1500); string before = Text();
                var engines = new List<System.Diagnostics.Process>();
                foreach (var engine in System.Diagnostics.Process.GetProcesses()) if (engine.ProcessName == "hajime-engine-host" || engine.ProcessName == "hajime-engine") engines.Add(engine);
                foreach (var engine in engines) NtSuspendProcess(engine.Handle);
                Press(0x0D); Press(0x09); Type("abc");
                var clock = System.Diagnostics.Stopwatch.StartNew(); string last = null; bool stopped = true;
                while (clock.ElapsedMilliseconds < 25000) {
                    if (stopped && clock.ElapsedMilliseconds > 12000) { foreach (var engine in engines) NtResumeProcess(engine.Handle); stopped = false; }
                    string now = Text().Replace("\r\n", "/") + " | 確定 " + Counts() + " | 移った先 " + OtherText();
                    if (now != last) { Console.WriteLine("  " + i + "\t+" + clock.ElapsedMilliseconds + " ms\t" + now); Console.Out.Flush(); last = now; }
                    Thread.Sleep(20);
                }
                Console.WriteLine("まとめ\tstop " + i + " 止める前 " + before + " → 元の欄 " + Text().Replace("\r\n", "/") + "，移った先 " + OtherText()); Console.Out.Flush();
            }
        } else if (mode == "idle-on" || mode == "idle-off") {
            // 変換中の文字が無いとき(idle-on)と，日本語入力がオフのとき(idle-off)の矢印キー．押してから入力位置が動くまでの時間
            Type("ka"); Press(0x0D); Thread.Sleep(limited ? 20000 : 1500);
            window.Dispatcher.Invoke(new Action(() => { InputMethod.Current.ImeState = mode == "idle-on" ? InputMethodState.On : InputMethodState.Off; box.Text = new string('x', 400); box.CaretIndex = 400; }));
            Thread.Sleep(limited ? 20000 : 1500);
            var times = new List<double>(); int lost = 0;
            for (int i = 0; i < 100; i++) {
                int from = (int)box.Dispatcher.Invoke(new Func<int>(() => box.CaretIndex));
                var clock = System.Diagnostics.Stopwatch.StartNew(); gap = 0; Press(0x25); gap = -1;
                while (clock.ElapsedMilliseconds < 2000 && (int)box.Dispatcher.Invoke(new Func<int>(() => box.CaretIndex)) == from) Thread.Sleep(0);
                if (clock.ElapsedMilliseconds >= 2000) lost++; else times.Add(clock.Elapsed.TotalMilliseconds);
                Thread.Sleep(20);
            }
            times.Sort();
            Console.WriteLine("まとめ\t" + mode + " 矢印 100 回: 中央 " + times[times.Count / 2].ToString("0.0") + " ms，99 番目 " + times[Math.Min(98, times.Count - 1)].ToString("0.0") + " ms，2 秒で動かない " + lost + " 回"); Console.Out.Flush();
        } else if (mode.StartsWith("edge-") || mode.StartsWith("edgeplain-") || mode.StartsWith("edgetext-") || mode.StartsWith("edgeq-")) {
            // Edge の欄でも，続けて打つ場面を見る．ページは，欄の中身を窓の題に出す(パスワードは，字数と打ったとおりかだけ)
            int interval = int.Parse(mode.Split('-')[1]); expected = "aabbbcdefgh"; int bad = 0;
            string page = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "edge_test.html");
            System.IO.File.WriteAllText(page, "<!doctype html><meta charset=utf-8><title>EDGETEST</title><textarea id=a autofocus></textarea><input id=b type=" + (mode.StartsWith("edgetext-") ? "text" : "password") + "><script>" +
                "const a=document.getElementById('a'),b=document.getElementById('b');setInterval(()=>{document.title='EDGETEST a='+a.value.replace(/\\n/g,'/')+' b='+b.value.length+(b.value==='" + expected + "'?' same':' differ@'+[...b.value].findIndex((c,i)=>c!=='" + expected + "'[i])+([...b.value].sort().join('')===[...'" + expected + "'].sort().join('')?' 並びだけ違う':' 字が違う'))+' f='+(document.activeElement.id||'none')},50);</script>");
            string edge = new[] { @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", @"C:\Program Files\Microsoft\Edge\Application\msedge.exe" }[0];
            System.Diagnostics.Process.Start(edge, "--no-first-run --no-default-browser-check --user-data-dir=\"" + System.IO.Path.Combine(System.IO.Path.GetTempPath(), "edge_profile") + "\" --app=\"file:///" + page.Replace('\\', '/') + "\"");
            Thread.Sleep(12000);
            Func<System.Diagnostics.Process> find = () => { foreach (var process in System.Diagnostics.Process.GetProcessesByName("msedge")) if (process.MainWindowTitle.Contains("EDGETEST")) return process; return null; };
            window.Dispatcher.Invoke(new Action(() => window.Topmost = false));
            for (int i = 1; i <= (mode.StartsWith("edgeq-") ? 4 : 20); i++) {
                var process = find(); if (process == null) { Console.WriteLine("まとめ\tedge の窓が見つかりません"); break; }
                SetForegroundWindow(process.MainWindowHandle); Thread.Sleep(300); Press(0x74); Thread.Sleep(2500);
                bool usesIme = !mode.StartsWith("edgeplain-");
                gap = interval; Type("kyouhaiitenkidesune"); if (usesIme) Press(0x0D); Press(0x09); Type(expected); gap = -1; Thread.Sleep(limited ? 25000 : 3000);
                process = find(); string title = process == null ? "(窓が無い)" : process.MainWindowTitle;
                if (!title.Contains("a=" + (usesIme ? "今日はいい天気ですね" : "kyouhaiitenkidesune") + " b=" + expected.Length + " same")) { bad++; Console.WriteLine("  " + i + "\t" + title); }
                Console.Out.Flush();
            }
            Console.WriteLine("まとめ\t" + mode + " 20 回のうち，期待と違う " + bad + " 回"); Console.Out.Flush();
        } else if (mode.StartsWith("twotabs-")) {
            // 返事を待つあいだに Tab を 2 回打つ: 元 → A(パスワード) → B．それぞれに打った字が入るか
            window.Dispatcher.Invoke(new Action(() => { plain.IsTabStop = false; })); int bad = 0;
            for (int i = 1; i <= 10; i++) {
                Reset(); gap = int.Parse(mode.Split('-')[1]); Type("kyouhaiitenkidesune"); Press(0x0D); Press(0x09); Type("abc"); Press(0x09); Type("abc"); gap = -1;
                Thread.Sleep(limited ? 25000 : 3000); string where = Text() + " " + OtherText();
                if (where != "今日はいい天気ですね ふつう=[] 秘密の欄A(3 字，打った字だけ) 秘密の欄B(3 字，打った字だけ)") { bad++; Console.WriteLine("  " + i + "\t" + where); }
                Console.Out.Flush();
            }
            Console.WriteLine("まとめ\t" + mode + " 10 回のうち，期待と違う " + bad + " 回"); Console.Out.Flush();
        } else if (mode.StartsWith("stay-")) {
            // アプリを開いたまま，エンジンを 18 回起動し直す．stay-<wpf か form か note>-<間隔>．パスワード欄に注目がある間に替える(wpf)
            string app = mode.Split('-')[1]; int interval = int.Parse(mode.Split('-')[2]); int raw = 0, other = 0; IntPtr note = IntPtr.Zero, edit = IntPtr.Zero;
            if (app == "form") OpenForm();
            if (app == "note") {
                window.Dispatcher.Invoke(new Action(() => window.Topmost = false));
                System.Diagnostics.Process.Start("notepad.exe"); Thread.Sleep(4000);
                note = FindWindowW("Notepad", null); edit = FindWindowExW(note, IntPtr.Zero, "Edit", null); SetForegroundWindow(note); Thread.Sleep(1500);
                if (edit == IntPtr.Zero) { Console.WriteLine("まとめ\tメモ帳の欄が見つかりません"); }
            }
            for (int i = 1; i <= 18; i++) {
                if (app == "note") { SendMessageW(edit, 0x000C, IntPtr.Zero, new StringBuilder("")); SetForegroundWindow(note); } else Reset();
                if (app == "wpf") window.Dispatcher.Invoke(new Action(() => { secret.Focus(); }));
                Thread.Sleep(300); StartEngine(true); Thread.Sleep(9000);
                if (app == "wpf") { window.Dispatcher.Invoke(new Action(() => { box.Focus(); })); Thread.Sleep(300); }
                gap = interval; Type("kyouhaiitenkidesune"); if (app == "wpf") Press(0x09); else Press(0x0D); gap = -1; Thread.Sleep(2000);
                string text; if (app == "note") { var read = new StringBuilder(200); SendMessageW(edit, 0x000D, (IntPtr)200, read); text = read.ToString(); } else text = Text();
                if (text.Contains("kyou")) raw++; else if (text != "今日はいい天気ですね") other++;
                if (text != "今日はいい天気ですね") Console.WriteLine("  " + i + "\t" + text.Replace("\r\n", "/")); Console.Out.Flush();
            }
            Console.WriteLine("まとめ\t" + mode + " 起動し直し 18 回のうち，英字のまま " + raw + " 回，ほかの違い " + other + " 回"); Console.Out.Flush();
        } else if (mode == "stopmain") {
            // 文を打った直後に，計算しているスレッドだけを 30 秒止める(計算が本当に止まった形)．進みに答えるスレッドは動いている
            for (int i = 1; i <= 4; i++) {
                Reset(); Thread.Sleep(3000); int before = committed; gap = 10; Type("kyouhaiitenkidesune"); Press(0x0D); gap = -1;
                string note; IntPtr busy = StopBusy(out note); var clock = System.Diagnostics.Stopwatch.StartNew(); long at = -1; bool early = committed > before;
                if (busy == IntPtr.Zero) { Console.WriteLine("まとめ\tstopmain " + i + " 止められません " + note); Thread.Sleep(15000); continue; }
                while (clock.ElapsedMilliseconds < 30000) { if (at < 0 && committed > before) at = clock.ElapsedMilliseconds; Thread.Sleep(20); }
                string text = Text().Replace("\r\n", "/"); ResumeThread(busy); Thread.Sleep(15000);
                Console.WriteLine("まとめ\tstopmain " + i + " " + note + "，止める前に確定済み " + early + "，止めてから確定まで " + at + " ms，止めているあいだの欄 " + text + "，動かしたあと " + Text().Replace("\r\n", "/")); Console.Out.Flush();
            }
        } else if (mode == "stophold") {
            // 計算しているスレッドを 80 秒止めておく(そのあいだの進みを progress_margin.ps1 で測る)
            Reset(); Thread.Sleep(3000); gap = 10; Type("kyouhaiitenkidesune"); Press(0x0D); gap = -1;
            string held; IntPtr stopped = StopBusy(out held); Console.WriteLine("まとめ\tstophold " + (stopped == IntPtr.Zero ? "止められません " : "") + held); Console.Out.Flush();
            if (stopped != IntPtr.Zero) { Thread.Sleep(80000); ResumeThread(stopped); }
        } else if (mode == "clear") {
            // 確定の返事を待つあいだにアプリが欄を空にし，続けて打つ．キーが効かなくならないか
            for (int i = 1; i <= 10; i++) {
                Reset(); gap = 10; Type("kyouhaiitenkidesune"); Press(0x0D);
                window.Dispatcher.Invoke(new Action(() => box.Clear()));
                Type("sora"); gap = -1; Thread.Sleep(limited ? 20000 : 2000); Press(0x0D); Thread.Sleep(limited ? 15000 : 1500);
                Console.WriteLine("  " + i + "\t空にしたあと sora と打って確定: " + Text().Replace("\r\n", "/")); Console.Out.Flush();
            }
        } else if (mode == "guard-held") {
            // 起動を待って溜めた文字を見せているあいだに欄を移る．つながる時刻をねらって，移る時間をずらす
            for (int wait = 100; wait <= 1000; wait += 50) {
                StartEngine(true); Thread.Sleep(6000); Reset(); Type("ka"); Press(0x0D); Thread.Sleep(300); Reset();
                StartEngine(false); Thread.Sleep(300); gap = 20; Type("kyou"); gap = -1; string shown = Text();
                System.Diagnostics.Process.Start(enginePath); Thread.Sleep(wait);
                window.Dispatcher.Invoke(new Action(() => { plain.Focus(); })); Thread.Sleep(4000);
                Console.WriteLine("  " + wait + " ms\t見せていた " + shown + "\t元の欄 " + Text() + "\t" + OtherText() + "\t確定 " + Counts()); Console.Out.Flush();
            }
        } else if (mode == "guard-window") {
            // 返事を待つあいだに別の窓へ移る．使われなかった 2 つ目の Enter が，移った先に入らないか
            TextBox far = null; Window second = null; var ready = new ManualResetEvent(false);
            var thread = new Thread(() => {
                far = new TextBox { AcceptsReturn = true }; second = new Window { Title = "far", Width = 300, Height = 200, Content = far };
                second.Loaded += (sender, e) => ready.Set(); second.Show(); System.Windows.Threading.Dispatcher.Run();
            }); thread.SetApartmentState(ApartmentState.STA); thread.IsBackground = true; thread.Start(); ready.WaitOne();
            for (int i = 1; i <= 5; i++) {
                window.Dispatcher.Invoke(new Action(() => SetForegroundWindow(new WindowInteropHelper(window).Handle))); Reset(); Thread.Sleep(2000);
                gap = 20; Type("kyouhaiitenkidesune"); Press(0x0D); Press(0x0D); gap = -1;
                second.Dispatcher.Invoke(new Action(() => { SetForegroundWindow(new WindowInteropHelper(second).Handle); second.Activate(); far.Focus(); }));
                Thread.Sleep(20000);
                string got = (string)second.Dispatcher.Invoke(new Func<string>(() => { string value = far.Text; far.Clear(); return value; }));
                Console.WriteLine("  " + i + "\t元の欄 " + Text().Replace("\r\n", "/") + "\t別の窓に入った " + got.Length + " 字\t確定 " + Counts()); Console.Out.Flush();
            }
        } else if (mode == "guard-first") {
            // 1 文字目の返事が届く前に欄を移る
            for (int i = 1; i <= 8; i++) {
                Reset(); Thread.Sleep(2000); gap = 5; Type(i % 2 == 0 ? "k" : "kyou"); gap = -1; string shown = Text();
                window.Dispatcher.Invoke(new Action(() => { plain.Focus(); })); Thread.Sleep(8000);
                string before = Text() + " | " + Counts(); Type("kana"); Press(0x0D); Thread.Sleep(8000);
                Console.WriteLine("  " + i + "\t移る前 [" + shown + "]\t移ったあと " + before + "\t最後 " + Text() + " | " + Counts() + "\t" + OtherText()); Console.Out.Flush();
            }
        } else if (mode.StartsWith("keys-")) {
            // Enter のすぐあとの Tab，Shift+Tab，左の矢印が，1 回だけ効くか．どの欄にも Tab で移れる(並びは 元，ふつう，A，B)
            window.Dispatcher.Invoke(new Action(() => { moved = 0; }));
            Type("kyouhaiitenkidesune"); Press(0x0D);
            if (mode == "keys-tab") Press(0x09);
            else if (mode == "keys-shifttab") { Hold(0x10, false); Press(0x09); Hold(0x10, true); }
            else Press(0x25);
            Thread.Sleep(20000);
            Log("元の欄"); Others("移った先の最後");
            Note("キーの効き", (string)window.Dispatcher.Invoke(new Func<string>(() => {
                var now = Keyboard.FocusedElement;
                string field = now == box ? "元の欄" : now == plain ? "ふつう" : now == secret ? "A" : now == scoped ? "B" : "ほか";
                return "今の欄 " + field + "，移った回数 " + moved + "，入力位置 終わりから " + (box.Text.Length - box.CaretIndex) + " 字";
            })));
        } else if (mode.StartsWith("move-")) {
            // 返事を待つあいだに，ほかの欄(text，password，scope = パスワードの指定のある TextBox)へ移って打つ．move-open-* は Enter を押さずに移る
            bool open = mode.StartsWith("move-open-"), tab = mode.StartsWith("move-tab-");
            Control other = mode.EndsWith("password") ? (Control)secret : mode.EndsWith("scope") ? scoped : plain;
            Type("kyouhaiitenkidesune"); if (!open) Press(0x0D);
            if (tab) {
                // Enter のすぐあとに Tab のキーで移る
                window.Dispatcher.Invoke(new Action(() => { foreach (var field in new Control[] { plain, secret, scoped }) field.IsTabStop = field == other; }));
                Press(0x09);
                var waited = System.Diagnostics.Stopwatch.StartNew();
                while (waited.ElapsedMilliseconds < 60000 && !(bool)window.Dispatcher.Invoke(new Func<bool>(() => other.IsKeyboardFocusWithin))) Thread.Sleep(20);
                Note("Tab で移るまで", waited.ElapsedMilliseconds + " ms" + (waited.ElapsedMilliseconds >= 60000 ? " 移らなかった" : ""));
            } else {
                Log("打った");
                window.Dispatcher.Invoke(new Action(() => { other.Focus(); }));
            }
            Thread.Sleep(100); Type("abc"); Log("移って打った"); Others("移った先");
            var clock = System.Diagnostics.Stopwatch.StartNew(); string last = null;
            while (clock.ElapsedMilliseconds < (limited ? 30000 : 6000)) {
                string now = Text() + " | 確定 " + Counts() + " | 移った先 " + OtherText();
                if (now != last) { Console.WriteLine("+" + clock.ElapsedMilliseconds + " ms\t" + now); Console.Out.Flush(); last = now; }
                if (clock.ElapsedMilliseconds > (limited ? 20000 : 5000)) break;
                Thread.Sleep(50);
            }
            Log("元の欄"); Others("移った先の最後");
        } else if (mode == "slow" || mode == "kill") {
            // 打ってすぐ Enter を押し，返事が遅いあいだ何も押さずに待つ．そのあと，次の文字を打つ
            Type("kyouhaiitenkidesune"); Log("打った"); Press(0x0D);
            if (mode == "kill") {
                // 返事を待っているあいだにエンジンが落ち，起動し直す(起動し直したエンジンは絞らない)
                Thread.Sleep(300); Log("止める前");
                foreach (var engine in System.Diagnostics.Process.GetProcesses()) {
                    if (engine.ProcessName != "hajime-engine-host" && engine.ProcessName != "hajime-engine") continue;
                    string path = engine.MainModule.FileName;
                    engine.Kill(); engine.WaitForExit(); System.Diagnostics.Process.Start(path);
                }
            }
            var clock = System.Diagnostics.Stopwatch.StartNew(); string last = null;
            while (clock.ElapsedMilliseconds < 240000 && !(clock.ElapsedMilliseconds > 5000 && committed > 0)) {
                string now = Text() + " | 確定 " + Counts();
                if (now != last) { Console.WriteLine("+" + clock.ElapsedMilliseconds + " ms\t" + now); Console.Out.Flush(); last = now; }
                Thread.Sleep(20);
            }
            Note("確定まで", clock.ElapsedMilliseconds + " ms"); Log("待った"); Type("a"); Press(0x0D); Thread.Sleep(60000); Log("次の字のあと");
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
        if (watches) NoteScreen();
        Log("終わり");
        window.Dispatcher.Invoke(new Action(() => window.Close()));
    }

    static object Fields() {
        plain = new TextBox { FontSize = 24 }; scoped = new TextBox { FontSize = 24 }; secret = new PasswordBox { FontSize = 24 };
        InputMethod.SetInputScope(scoped, new InputScope { Names = { new InputScopeName(InputScopeNameValue.Password) } });
        var panel = new StackPanel();
        foreach (var field in new Control[] { box, plain, secret, scoped }) {
            panel.Children.Add(field);
            field.GotKeyboardFocus += (sender, e) => { if (e.NewFocus == sender) moved++; };
        }
        return panel;
    }

    [STAThread]
    static int Main(string[] arguments) {
        Console.OutputEncoding = new UTF8Encoding(false);
        box = new TextBox { FontSize = 24, AcceptsReturn = true };
        Watch();
        window = new Window { Title = "wpf_clear", Width = 700, Height = 240, Topmost = true, Content = Fields() };
        window.Loaded += (sender, e) => {
            var worker = new Thread(() => Run(arguments[0])) { IsBackground = true };
            worker.Start();
        };
        new Application().Run(window);
        return 0;
    }
}
