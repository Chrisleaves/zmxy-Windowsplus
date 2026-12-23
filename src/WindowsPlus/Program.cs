using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace WindowsPlus
{
    internal static class Program
    {
        internal const string Version = "1.1.0";

        [STAThread]
        private static int Main(string[] args)
        {
            Options options;
            try
            {
                options = Options.Parse(args);
            }
            catch (Exception ex)
            {
                Fail(null, "windowsplus 参数错误：" + ex.Message, 2, false);
                return 2;
            }

            if (options.ShowHelp)
            {
                Native.MessageBox(IntPtr.Zero, Options.HelpText, "windowsplus " + Version, 0x40);
                return 0;
            }
            if (options.ShowVersion)
            {
                Native.MessageBox(IntPtr.Zero, "windowsplus " + Version, "windowsplus", 0x40);
                return 0;
            }

            string baseDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            Logger log = new Logger(Path.Combine(Path.Combine(baseDir, "logs"), "windowsplus.log"));
            try
            {
                log.Write("=== windowsplus " + Version + " start ===");
                bool explicitApp = !string.IsNullOrEmpty(options.AppDir) || !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WINDOWSPLUS_APP_DIR"));
                string appDir = ResolveAppDir(options.AppDir, baseDir);
                string airExe = Path.Combine(appDir, "zmxy_online.exe");
                ValidateApp(appDir, airExe, !explicitApp);

                WindowTarget target = WindowFinder.FindExisting();
                string action;
                if (options.AttachOnly && target.Handle == IntPtr.Zero)
                {
                    throw new InvalidOperationException("当前没有找到正在运行的造梦西游online窗口。请先通过 windowsplus.exe 启动游戏，或不带 --attach 运行 windowsplus。");
                }
                if (target.Handle == IntPtr.Zero || options.ForceNew)
                {
                    action = "launch";
                    target = LaunchAndWait(airExe, appDir, options.TimeoutSeconds, log);
                }
                else
                {
                    action = "attach";
                    if (!string.IsNullOrEmpty(target.ExecutablePath) && !SamePath(target.ExecutablePath, airExe))
                    {
                        throw new InvalidOperationException("检测到另一个造梦西游窗口正在运行：\r\n" + target.ExecutablePath + "\r\n\r\n那通常是官方原版窗口。原版在进入游戏后会切换为固定尺寸，windowsplus 无法在不改动原版的前提下放大它。\r\n请先关闭该窗口，再重新运行 windowsplus.exe；windowsplus 会从自己的隔离副本启动带窗口适配的运行时。");
                    }
                    log.Write("found existing game window pid=" + target.ProcessId.ToString(CultureInfo.InvariantCulture) + " hwnd=" + Hex(target.Handle));
                }

                WindowMetrics before = WindowEnhancer.Read(target.Handle);
                log.Write("action=" + action + " exe=" + airExe);
                log.Write("before style=" + Hex(before.Style) + " window=" + before.WindowRect.Width + "x" + before.WindowRect.Height + " client=" + before.ClientRect.Width + "x" + before.ClientRect.Height + " maximized=" + before.Maximized);

                WindowMetrics after = WindowEnhancer.Enable(target.Handle, !options.NoMaximize);
                log.Write("after style=" + Hex(after.Style) + " window=" + after.WindowRect.Width + "x" + after.WindowRect.Height + " client=" + after.ClientRect.Width + "x" + after.ClientRect.Height + " maximized=" + after.Maximized);
                log.Write("result=ok pid=" + target.ProcessId.ToString(CultureInfo.InvariantCulture) + " hwnd=" + Hex(target.Handle));
                return 0;
            }
            catch (Exception ex)
            {
                log.Write("ERROR " + ex.ToString());
                string message = ex.Message;
                if (ex is Win32Exception)
                {
                    Win32Exception w = (Win32Exception)ex;
                    if (w.NativeErrorCode == 5)
                    {
                        message = "无法调整正在运行的游戏窗口（系统拒绝访问）。\r\n\r\n请先完全关闭通过官方启动器打开的游戏，再从 windowsplus.exe 启动。windowsplus 会以当前用户权限启动自己的隔离运行时，不需要管理员权限。";
                    }
                }
                if (!options.Quiet)
                {
                    Fail(null, "windowsplus 未能完成窗口放大：\r\n\r\n" + message, 1, true);
                }
                return 1;
            }
        }

        private static void Fail(Logger log, string message, int code, bool alreadyLogged)
        {
            Native.MessageBox(IntPtr.Zero, message, "windowsplus " + Version + " - 无法启动", 0x10);
            Environment.ExitCode = code;
        }

        private static string ResolveAppDir(string explicitPath, string baseDir)
        {
            if (!string.IsNullOrEmpty(explicitPath))
                return Path.GetFullPath(explicitPath).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

            string env = Environment.GetEnvironmentVariable("WINDOWSPLUS_APP_DIR");
            if (!string.IsNullOrEmpty(env))
                return Path.GetFullPath(env).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

            DirectoryInfo current = new DirectoryInfo(baseDir);
            for (int depth = 0; current != null && depth < 8; depth++, current = current.Parent)
            {
                string candidate = Path.Combine(current.FullName, "runtime\\ZmxyolPlus");
                if (Directory.Exists(candidate))
                    return candidate;
                if (File.Exists(Path.Combine(current.FullName, "src\\WindowsPlus\\Program.cs")))
                {
                    throw new DirectoryNotFoundException("windowsplus 的隔离运行时尚未部署。请先在项目根目录运行 tools\\deploy-runtime.ps1。");
                }
            }
            throw new DirectoryNotFoundException("找不到 windowsplus 隔离运行时。请把 windowsplus.exe 留在 plugin\\windowsplus\\dist，或先运行 tools\\deploy-runtime.ps1。");
        }

        private static void ValidateApp(string appDir, string airExe, bool requirePatchedRuntime)
        {
            string[] required = new string[]
            {
                airExe,
                Path.Combine(appDir, "zmair.swf"),
                Path.Combine(appDir, "META-INF\\AIR\\application.xml"),
                Path.Combine(appDir, "Adobe AIR\\Versions\\1.0\\Adobe AIR.dll")
            };
            foreach (string file in required)
            {
                if (!File.Exists(file))
                    throw new FileNotFoundException("原版 app 运行文件不完整，缺少：" + file);
            }
            if (requirePatchedRuntime && !File.Exists(Path.Combine(appDir, "zmair-original.swf")))
                throw new InvalidOperationException("windowsplus 隔离运行时缺少原始外壳备份 zmair-original.swf。请重新运行 tools\\deploy-runtime.ps1。");
        }

        private static bool SamePath(string left, string right)
        {
            try
            {
                return string.Equals(Path.GetFullPath(left).TrimEnd('\\'), Path.GetFullPath(right).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        private static WindowTarget LaunchAndWait(string airExe, string appDir, int timeoutSeconds, Logger log)
        {
            ProcessStartInfo start = new ProcessStartInfo(airExe);
            start.WorkingDirectory = appDir;
            start.UseShellExecute = false;
            Process process = Process.Start(start);
            if (process == null)
                throw new InvalidOperationException("无法创建 AIR 外壳进程。");

            uint pid = unchecked((uint)process.Id);
            log.Write("launched windowsplus isolated runtime pid=" + pid.ToString(CultureInfo.InvariantCulture));
            Stopwatch watch = Stopwatch.StartNew();
            while (watch.ElapsedMilliseconds < timeoutSeconds * 1000L)
            {
                WindowTarget found = WindowFinder.FindByPid(pid);
                if (found.Handle != IntPtr.Zero)
                    return found;
                if (process.HasExited)
                    throw new InvalidOperationException("AIR 外壳启动后提前退出（退出码 " + process.ExitCode.ToString(CultureInfo.InvariantCulture) + "）。请先单独运行官方启动器确认它能正常打开。");
                Thread.Sleep(100);
            }
            throw new TimeoutException("等待 AIR 游戏窗口超时（" + timeoutSeconds.ToString(CultureInfo.InvariantCulture) + " 秒）。");
        }

        internal static string Hex(long value)
        {
            return "0x" + value.ToString("X8", CultureInfo.InvariantCulture);
        }

        internal static string Hex(IntPtr value)
        {
            return Hex(value.ToInt64());
        }
    }

    internal sealed class Options
    {
        public bool AttachOnly;
        public bool NoMaximize;
        public bool ForceNew;
        public bool Quiet;
        public bool ShowHelp;
        public bool ShowVersion;
        public string AppDir;
        public int TimeoutSeconds = 25;

        public const string HelpText =
            "windowsplus 1.1.0 - 造梦西游online 非侵入式窗口放大\r\n\r\n" +
            "用法：windowsplus.exe [选项]\r\n\r\n" +
            "默认：启动 windowsplus 的隔离运行时并把未修改的游戏内容等比放大到整个屏幕。\r\n" +
            "原版 app 和官方快捷方式保持只读、可随时照常使用。\r\n" +
            "  --attach          只放大已经由 windowsplus 启动的游戏窗口，不启动新进程\r\n" +
            "  --no-maximize     只启用可拖动缩放和最大化按钮，不自动最大化\r\n" +
            "  --new             即使已有窗口也新启动一份游戏\r\n" +
            "  --app <目录>       仅供开发：指定替代的运行目录（默认 runtime\\ZmxyolPlus）\r\n" +
            "  --timeout <秒>     等待窗口的超时，默认 25 秒\r\n" +
            "  --quiet           出错时不弹窗，只写 logs\\windowsplus.log\r\n" +
            "  --version         显示版本\r\n" +
            "  --help            显示本说明\r\n\r\n" +
            "只调整窗口样式、调用系统最大化，并在隔离副本中保持 AIR 舞台的等比适配；\r\n" +
            "不修改原版 app、游戏内容、账号、存档或设置。\r\n" +
            "关闭游戏即可完全恢复，官方启动器与桌面快捷方式保持原样。";

        public static Options Parse(string[] args)
        {
            Options o = new Options();
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].ToLowerInvariant();
                if (a == "--attach") o.AttachOnly = true;
                else if (a == "--no-maximize") o.NoMaximize = true;
                else if (a == "--new") o.ForceNew = true;
                else if (a == "--quiet") o.Quiet = true;
                else if (a == "--help" || a == "-h" || a == "/?") o.ShowHelp = true;
                else if (a == "--version") o.ShowVersion = true;
                else if (a == "--app")
                {
                    if (++i >= args.Length) throw new ArgumentException("--app 后面需要 app 目录");
                    o.AppDir = args[i];
                }
                else if (a == "--timeout")
                {
                    if (++i >= args.Length) throw new ArgumentException("--timeout 后面需要秒数");
                    int seconds;
                    if (!int.TryParse(args[i], NumberStyles.Integer, CultureInfo.InvariantCulture, out seconds) || seconds < 1 || seconds > 120)
                        throw new ArgumentException("--timeout 必须是 1 到 120 的整数");
                    o.TimeoutSeconds = seconds;
                }
                else throw new ArgumentException("未知参数：" + args[i]);
            }
            return o;
        }
    }

    internal sealed class Logger
    {
        private readonly string _path;
        public Logger(string path)
        {
            _path = path;
            try { Directory.CreateDirectory(Path.GetDirectoryName(path)); } catch { }
        }
        public void Write(string message)
        {
            try
            {
                string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture) + " " + message + Environment.NewLine;
                File.AppendAllText(_path, line, new UTF8Encoding(false));
            }
            catch { }
        }
    }

    internal struct WindowTarget
    {
        public IntPtr Handle;
        public uint ProcessId;
        public string ExecutablePath;
    }

    internal static class WindowFinder
    {
        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassNameW(IntPtr hWnd, StringBuilder className, int maxCount);
        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, bool inheritHandle, uint processId);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder exeName, ref uint size);
        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        public static WindowTarget FindExisting()
        {
            return Find(null);
        }

        public static WindowTarget FindByPid(uint pid)
        {
            return Find(pid);
        }

        private static WindowTarget Find(uint? wantedPid)
        {
            WindowTarget result = new WindowTarget();
            EnumWindows(delegate(IntPtr hWnd, IntPtr unused)
            {
                if (!IsWindowVisible(hWnd)) return true;
                StringBuilder sb = new StringBuilder(256);
                if (GetClassNameW(hWnd, sb, sb.Capacity) == 0) return true;
                if (sb.ToString() != "ApolloRuntimeContentWindow") return true;
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                if (wantedPid.HasValue)
                {
                    if (pid != wantedPid.Value) return true;
                }
                else
                {
                    try
                    {
                        Process p = Process.GetProcessById(unchecked((int)pid));
                        if (!string.Equals(p.ProcessName, "zmxy_online", StringComparison.OrdinalIgnoreCase)) return true;
                    }
                    catch { return true; }
                }
                result.Handle = hWnd;
                result.ProcessId = pid;
                result.ExecutablePath = GetExecutablePath(pid);
                return false;
            }, IntPtr.Zero);
            return result;
        }

        private static string GetExecutablePath(uint pid)
        {
            IntPtr process = OpenProcess(0x1000, false, pid);
            if (process == IntPtr.Zero) return "";
            try
            {
                StringBuilder path = new StringBuilder(1024);
                uint size = (uint)path.Capacity;
                if (QueryFullProcessImageNameW(process, 0, path, ref size)) return path.ToString();
                return "";
            }
            finally { CloseHandle(process); }
        }
    }

    internal sealed class WindowMetrics
    {
        public long Style;
        public Native.Rect WindowRect;
        public Native.Rect ClientRect;
        public bool Maximized;
    }

    internal static class WindowEnhancer
    {
        private const int GwlStyle = -16;
        private const long WsMaximizeBox = 0x00010000L;
        private const long WsThickFrame = 0x00040000L;
        private const uint SwpNoSize = 0x0001;
        private const uint SwpNoMove = 0x0002;
        private const uint SwpNoZOrder = 0x0004;
        private const uint SwpNoActivate = 0x0010;
        private const uint SwpFrameChanged = 0x0020;
        private const int SwMaximize = 3;

        public static WindowMetrics Read(IntPtr hwnd)
        {
            WindowMetrics m = new WindowMetrics();
            m.Style = Native.GetWindowLongPtr(hwnd, GwlStyle).ToInt64() & 0xffffffffL;
            if (!Native.GetWindowRect(hwnd, out m.WindowRect)) throw new Win32Exception(Marshal.GetLastWin32Error(), "读取窗口外框失败");
            if (!Native.GetClientRect(hwnd, out m.ClientRect)) throw new Win32Exception(Marshal.GetLastWin32Error(), "读取窗口客户区失败");
            m.Maximized = Native.IsZoomed(hwnd);
            return m;
        }

        public static WindowMetrics Enable(IntPtr hwnd, bool maximize)
        {
            WindowMetrics before = Read(hwnd);
            long wanted = before.Style | WsMaximizeBox | WsThickFrame;
            if (wanted != before.Style)
            {
                Native.SetLastError(0);
                IntPtr previous = Native.SetWindowLongPtr(hwnd, GwlStyle, new IntPtr(wanted));
                if (previous == IntPtr.Zero)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error != 0) throw new Win32Exception(error, "SetWindowLongPtr 失败");
                }
            }
            long verified = Native.GetWindowLongPtr(hwnd, GwlStyle).ToInt64() & 0xffffffffL;
            if ((verified & (WsMaximizeBox | WsThickFrame)) != (WsMaximizeBox | WsThickFrame))
                throw new InvalidOperationException("窗口样式未能生效。该窗口可能由更高权限的进程启动。");

            uint flags = SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpFrameChanged;
            if (!Native.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, flags))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "刷新窗口边框失败");

            // Adding a sizing frame consumes part of the old client area. Grow
            // the normal window by the same amount so non-maximized rendering
            // keeps its original logical size.
            WindowMetrics framed = Read(hwnd);
            int deltaWidth = before.ClientRect.Width - framed.ClientRect.Width;
            int deltaHeight = before.ClientRect.Height - framed.ClientRect.Height;
            WindowMetrics after = framed;
            if (deltaWidth > 0 || deltaHeight > 0)
            {
                if (!Native.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, before.WindowRect.Width + Math.Max(0, deltaWidth), before.WindowRect.Height + Math.Max(0, deltaHeight), SwpNoMove | SwpNoZOrder | SwpNoActivate))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "保持窗口客户区尺寸失败");
                after = Read(hwnd);
            }

            if (maximize)
            {
                Native.ShowWindow(hwnd, SwMaximize);
                for (int i = 0; i < 20 && !Native.IsZoomed(hwnd); i++) Thread.Sleep(50);
                if (!Native.IsZoomed(hwnd))
                    throw new InvalidOperationException("窗口已允许最大化，但系统未能将它最大化。请手动点击窗口的最大化按钮。");
            }
            Thread.Sleep(150);
            return maximize ? Read(hwnd) : after;
        }
    }

    internal static class Native
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct Rect
        {
            public int Left, Top, Right, Bottom;
            public int Width { get { return Right - Left; } }
            public int Height { get { return Bottom - Top; } }
        }

        [DllImport("kernel32.dll")]
        public static extern void SetLastError(uint errorCode);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)]
        public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)]
        public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll")]
        public static extern bool IsZoomed(IntPtr hWnd);
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool GetWindowRect(IntPtr hWnd, out Rect rect);
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool GetClientRect(IntPtr hWnd, out Rect rect);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);
        public static void MessageBox(IntPtr owner, string text, string caption, uint type)
        {
            MessageBoxW(owner, text, caption, type | 0x00040000);
        }
    }
}
