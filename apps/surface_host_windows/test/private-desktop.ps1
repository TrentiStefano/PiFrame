# Runs a command on a private Windows desktop that is never switched to, so that no window, popup
# or console of a probe can appear on screen or take the focus. Children inherit the desktop.
#   pwsh -File private-desktop.ps1 -CommandLine '"node.exe" script.mjs'
param([Parameter(Mandatory)][string]$CommandLine, [int]$LimitMs = 600000,
    # A window station of its own has a clipboard of its own: required by probes that write it.
    [switch]$OwnClipboard)
$ErrorActionPreference = 'Stop'
    Add-Type @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class PrivateDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct Startup {
        public int Size; public string Reserved, Desktop, Title;
        public int X, Y, Width, Height, Columns, Rows, Fill, Flags;
        public short Show, Extra; public IntPtr ExtraData, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Started { public IntPtr Process, Thread; public int Id, ThreadId; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode, int flags, uint access, IntPtr security);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowStation(string name, int flags, uint access, IntPtr security);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetProcessWindowStation(IntPtr station);
    [DllImport("user32.dll")] private static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetUserObjectInformation(IntPtr handle, int index, System.Text.StringBuilder value,
        int length, out int needed);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateProcess(string application, string commandLine, IntPtr process, IntPtr thread,
        bool inherit, uint flags, IntPtr environment, string directory, ref Startup startup, out Started started);
    [DllImport("kernel32.dll")] private static extern IntPtr GetStdHandle(int kind);
    [DllImport("kernel32.dll")] private static extern bool SetHandleInformation(IntPtr handle, int mask, int flags);
    [DllImport("kernel32.dll")] private static extern int WaitForSingleObject(IntPtr handle, int milliseconds);
    [DllImport("kernel32.dll")] private static extern bool TerminateProcess(IntPtr process, int code);
    [DllImport("kernel32.dll")] private static extern bool GetExitCodeProcess(IntPtr process, out int code);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);

    public static int Run(string commandLine, int limitMs, bool ownStation) {
        const uint AllAccess = 0x10000000;
        const int UseStandardHandles = 0x100, Inherit = 1;
        string name = "PiFrameProbes-" + Guid.NewGuid().ToString("N");
        IntPtr station = IntPtr.Zero, previous = GetProcessWindowStation(), desktop;
        string where = name;
        if (ownStation) {
            station = CreateWindowStation(null, 0, 0x0002037F, IntPtr.Zero);
            if (station == IntPtr.Zero) throw new Win32Exception();
            var stationName = new System.Text.StringBuilder(256);
            int needed;
            if (!GetUserObjectInformation(station, 2, stationName, 512, out needed)) throw new Win32Exception();
            if (stationName.ToString() == "WinSta0") throw new InvalidOperationException("Not a window station of its own.");
            if (!SetProcessWindowStation(station)) throw new Win32Exception();
            where = stationName + "\\" + name;
        }
        desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0, AllAccess, IntPtr.Zero);
        if (ownStation) SetProcessWindowStation(previous);
        if (desktop == IntPtr.Zero) throw new Win32Exception();
        try {
            var startup = new Startup { Desktop = where, Flags = UseStandardHandles,
                Input = GetStdHandle(-10), Output = GetStdHandle(-11), Error = GetStdHandle(-12) };
            startup.Size = Marshal.SizeOf(startup);
            foreach (var handle in new[] { startup.Input, startup.Output, startup.Error })
                SetHandleInformation(handle, Inherit, Inherit);
            Started started;
            if (!CreateProcess(null, commandLine, IntPtr.Zero, IntPtr.Zero, true, 0, IntPtr.Zero, null,
                    ref startup, out started)) throw new Win32Exception();
            int code;
            if (WaitForSingleObject(started.Process, limitMs) != 0) TerminateProcess(started.Process, 1);
            WaitForSingleObject(started.Process, limitMs);
            GetExitCodeProcess(started.Process, out code);
            CloseHandle(started.Thread);
            CloseHandle(started.Process);
            return code;
        }
        finally { CloseDesktop(desktop); }
    }
}
'@
exit [PrivateDesktop]::Run($CommandLine, $LimitMs, $OwnClipboard.IsPresent)
