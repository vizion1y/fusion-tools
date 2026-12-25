// Tether click helper for DaVinci Resolve (Windows), C# 5 so Windows' built-in compiler can build it.
// Started by Resolve (Fusion\Scripts\tether-click.scriptlib) and ends when that Resolve closes.
// It only listens to mouse clicks (raw input, like the Resolve Pet helper): it can't hold up or change them.
// Only when Resolve is the window in front AND the click lands on a Resolve window, and only when Fusion
// says it concerns Tether (named events set by Config\Tether.fu), so nothing is sent anywhere else:
//   Alt+click on a linked node in the node view ("Local\TetherNodeClick" set by the Comp_Activate_Tool event)
//                            -> Ctrl+Alt+F12 = Tether Select Linked,
//                               then, once Select Linked signals it's done, Ctrl+Alt+F8 = Combine On
//   Ctrl+click, Shift+click while Tether has Combine on ("Local\TetherCombineOwned" set)
//                            -> Ctrl+Alt+F11 = Tether Combine check (switches Combine off once the
//                               selection is no longer the linked group; Fusion doesn't report these clicks)
// The modifier is read when the button goes down and the key is sent when it comes up, so the click has
// reached Resolve first, and it still works if Alt is let go a moment before the mouse button.
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Tether
{
    public class Click : NativeWindow
    {
        [StructLayout(LayoutKind.Sequential)] struct RID { public ushort Page; public ushort Usage; public uint Flags; public IntPtr Target; }
        [StructLayout(LayoutKind.Sequential)] struct RIHEADER { public uint Type; public uint Size; public IntPtr Device; public IntPtr W; }
        [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
        [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int X, Y; public uint Data, Flags, Time; public IntPtr Extra; }
        [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort Vk, Scan; public uint Flags, Time; public IntPtr Extra; }
        [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT Mouse; [FieldOffset(0)] public KEYBDINPUT Key; }
        [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint Type; public INPUTUNION U; }

        [DllImport("user32.dll")] static extern bool RegisterRawInputDevices(RID[] d, uint n, uint size);
        [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr h, uint cmd, IntPtr data, ref uint size, uint header);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int k);
        [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] inputs, int size);
        [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
        [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr v);

        const int VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_F8 = 0x77, VK_F11 = 0x7A, VK_F12 = 0x7B;
        Process resolve;
        int pending;      // key to send when the left button comes up, 0 = none
        readonly System.Threading.EventWaitHandle selected =
            new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.AutoReset, "Local\\TetherSelected");
        readonly System.Threading.EventWaitHandle nodeClick =
            new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.AutoReset, "Local\\TetherNodeClick");
        readonly System.Threading.EventWaitHandle owned =
            new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.ManualReset, "Local\\TetherCombineOwned");

        public static string LogPath;      // set by TetherClick.ps1 -Log <file>, for troubleshooting
        static void Log(string s) { if (LogPath != null) try { System.IO.File.AppendAllText(LogPath, ((double)Stopwatch.GetTimestamp() / Stopwatch.Frequency).ToString("F4", System.Globalization.CultureInfo.InvariantCulture) + " " + s + "\r\n"); } catch { } }

        public static void Run(int resolvePid)
        {
            try { SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch { }
            Click c = new Click();
            try { c.resolve = Process.GetProcessById(resolvePid); IntPtr keep = c.resolve.Handle; } catch { return; }
            CreateParams cp = new CreateParams();
            cp.Caption = "TetherClick"; cp.Parent = (IntPtr)(-3);       // message-only window
            c.CreateHandle(cp);
            RID d = new RID(); d.Page = 1; d.Usage = 2; d.Flags = 0x100; d.Target = c.Handle;   // mouse, INPUTSINK
            if (!RegisterRawInputDevices(new RID[] { d }, 1, (uint)Marshal.SizeOf(typeof(RID)))) return;
            Timer t = new Timer(); t.Interval = 2000;
            t.Tick += delegate { if (c.resolve.HasExited) Application.Exit(); };
            t.Start();
            Application.Run();
        }

        static bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

        uint Owner(IntPtr h) { uint pid; GetWindowThreadProcessId(h, out pid); return pid; }

        bool OverResolve()
        {
            uint me = (uint)resolve.Id;
            if (Owner(GetForegroundWindow()) != me) return false;
            POINT p; if (!GetCursorPos(out p)) return false;
            return Owner(WindowFromPoint(p)) == me;
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x00FF) { try { Input(m.LParam); } catch { } }
            base.WndProc(ref m);
        }

        void Input(IntPtr h)
        {
            uint head = (uint)Marshal.SizeOf(typeof(RIHEADER)), size = 0;
            GetRawInputData(h, 0x10000003, IntPtr.Zero, ref size, head);
            if (size == 0 || size > 1024) return;
            IntPtr buf = Marshal.AllocHGlobal((int)size);
            try
            {
                if (GetRawInputData(h, 0x10000003, buf, ref size, head) != size) return;
                RIHEADER rh = (RIHEADER)Marshal.PtrToStructure(buf, typeof(RIHEADER));
                if (rh.Type != 0) return;                                          // mouse only
                ushort flags = (ushort)Marshal.ReadInt16(buf, (int)head + 4);      // RAWMOUSE.usButtonFlags
                if ((flags & 0x1) != 0)                                            // left button down
                {
                    pending = 0;
                    bool over = OverResolve(), alt = Down(VK_MENU), ctrl = Down(VK_CONTROL), shift = Down(VK_SHIFT);
                    if (LogPath != null) Log("down over=" + over + " alt=" + alt + " ctrl=" + ctrl + " shift=" + shift);
                    if (!over) return;
                    if (alt) pending = VK_F12;
                    else if ((ctrl || shift) && owned.WaitOne(0)) pending = VK_F11;
                }
                if ((flags & 0x2) != 0 && LogPath != null) Log("up pending=" + pending);
                if ((flags & 0x2) != 0 && pending != 0)                            // left button up
                {
                    int key = pending; pending = 0;
                    if (key == VK_F12)
                    {
                        // Only if Fusion reported this Alt+click on a linked node (it usually has by now; allow a
                        // little longer when Resolve is busy). Anywhere else nothing is sent.
                        bool hit = nodeClick.WaitOne(300);
                        if (LogPath != null) Log("linked node clicked=" + hit);
                        if (!hit) return;
                        selected.Reset();
                    }
                    Send(key);
                    if (key == VK_F12)
                    {
                        // Select Linked selects the group with Combine off; Combine goes on with Ctrl+Alt+F8 once
                        // Resolve has handled the click and the selection and redrawn the Inspector (both at once
                        // leaves the Inspector showing one node; switching Combine on first takes ~600 ms).
                        // Select Linked sets the "Local\TetherSelected" event when it's done; the F8 key has to
                        // arrive after that (one that's already waiting is handled before the redraw). Nothing linked
                        // under the click: no event, no F8.
                        bool done = selected.WaitOne(500);
                        if (LogPath != null) Log("select signalled=" + done);
                        if (done) Send(VK_F8);
                    }
                }
            }
            finally { Marshal.FreeHGlobal(buf); }
        }

        static INPUT Key(int vk, bool up)
        {
            INPUT i = new INPUT(); i.Type = 1;
            i.U.Key.Vk = (ushort)vk; i.U.Key.Scan = (ushort)MapVirtualKey((uint)vk, 0); i.U.Key.Flags = up ? 2u : 0u;
            return i;
        }

        // Ctrl+Alt+key. Shift is let go for a moment if it's held (Ctrl+Alt+Shift+key would be another shortcut),
        // and Ctrl/Alt are only pressed and let go here when you aren't holding them yourself.
        static void Send(int vk)
        {
            bool shift = Down(VK_SHIFT), ctrl = Down(VK_CONTROL), alt = Down(VK_MENU);
            System.Collections.Generic.List<INPUT> l = new System.Collections.Generic.List<INPUT>();
            if (shift) l.Add(Key(VK_SHIFT, true));
            if (!ctrl) l.Add(Key(VK_CONTROL, false));
            if (!alt) l.Add(Key(VK_MENU, false));
            l.Add(Key(vk, false)); l.Add(Key(vk, true));
            if (!alt) l.Add(Key(VK_MENU, true));
            if (!ctrl) l.Add(Key(VK_CONTROL, true));
            if (shift) l.Add(Key(VK_SHIFT, false));
            INPUT[] a = l.ToArray();
            SendInput((uint)a.Length, a, Marshal.SizeOf(typeof(INPUT)));
        }
    }
}
